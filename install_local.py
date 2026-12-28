"""安装可选的本机组件：下载、核对、试用一遍，全部成功才启用。

默认装本机识别（Whisper），加 --translator 装本机翻译（Hy-MT3）。
设置窗口和 install.sh --with-local 都调用它。进度写到标准输出，每行一句，最后一行是结果。
"""

import fcntl
import hashlib
import json
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import threading
import urllib.error
import urllib.request
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
from meeting_translate import config  # noqa: E402
from meeting_translate.i18n import t  # noqa: E402

NEED_GB = 6  # 组件和模型装好约 3 GB，下载和解压时还要留出余量
_JSON = False

# 本机翻译用的两个文件，版本固定。换版本时，providers.json 里的 server 和 weights 要一起改
TRANSLATOR_GB = 3  # 下载约 1.4 GB，留出解压和系统运行的余量
RUNTIME = (
    "https://github.com/ggml-org/llama.cpp/releases/download/b13735/llama-b13735-bin-macos-arm64.tar.gz",
    "2a8e235b089ba4153fda75624be15b431543e180b1824c9f8c4ea7cc7567d578",
)
WEIGHTS = (
    "https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/resolve/02969629feae5b30a9c084179517a5de188f8862/Hy-MT3-1.8B-Q4_K_M.gguf",
    "bae6e591103654ff43ef0de7d1492f6e6df1f955505f6bb2cc52e86fc399a942",
)


def say(text, state="running"):
    if _JSON:
        print(json.dumps({"state": state, "message": text}, ensure_ascii=False), flush=True)
    else:
        print(text, flush=True)


def folder_mb(folder):
    total = 0
    for path in folder.rglob("*"):
        try:
            total += path.lstat().st_size if path.is_file() and not path.is_symlink() else 0
        except OSError:  # 下载中的临时文件随时会改名
            pass
    return total // 1_000_000


@contextmanager
def progress(text, folder):
    """下载期间每两秒报一次已经下到多少，免得看起来像卡住。"""
    say(text, "running")
    finished = threading.Event()

    def report():
        while not finished.wait(2):
            say(t("{0}，已有 {1} MB", text, folder_mb(folder)), "running")

    thread = threading.Thread(target=report, daemon=True)
    thread.start()
    try:
        yield
    finally:
        finished.set()
        thread.join()


def install():
    cfg = config.load_config()
    target = config.local_packages()
    if shutil.disk_usage(target.parent).free < NEED_GB * 1_000_000_000:
        raise config.UserError(t("磁盘空间不够，请先腾出 {0} GB", NEED_GB))
    downloads = target.parent / ".downloads"  # 失败后重试时接着用，装好就删
    with tempfile.TemporaryDirectory(dir=target.parent, prefix=".new-") as stage:
        packages = target
        if not target.is_dir():
            packages = Path(stage, "packages")
            pip = [
                sys.executable,
                "-IB",
                "-m",
                "pip",
                "install",
                "--quiet",
                "--disable-pip-version-check",
            ]
            pip += ["--only-binary", ":all:", "--target", str(packages), "--cache-dir", str(downloads)]
            with progress(t("正在下载并安装识别组件（约 300 MB）"), downloads):
                subprocess.run([*pip, "-r", str(ROOT / "requirements-local.txt")], check=True)
        sys.path.insert(0, str(packages))
        from meeting_translate.local import model_path

        with progress(t("正在准备模型（约 1600 MB）"), config.data_path(cfg["model_cache"])):
            model = model_path(cfg, download=True)
        say(t("正在试认一段声音"), "running")
        import numpy as np

        from meeting_translate.local import whisper

        whisper(np.zeros(16000, dtype=np.float32), "en", fast=True, model=model)
        if packages != target:
            packages.rename(target)
    shutil.rmtree(downloads, ignore_errors=True)


def download(source, target):
    """断了可以接着下。内容和预期的不一样就删掉，不留下来路不明的文件。"""
    url, expected = source
    have = target.stat().st_size if target.is_file() else 0
    if not have or _sha256(target) != expected:
        headers = {"User-Agent": "Hearlate", **({"Range": f"bytes={have}-"} if have else {})}
        try:
            with urllib.request.urlopen(
                urllib.request.Request(url, headers=headers), timeout=60
            ) as reply:
                with target.open("ab" if have and reply.status == 206 else "wb") as out:
                    shutil.copyfileobj(reply, out, 1 << 20)
        except urllib.error.HTTPError as exc:
            if exc.code != 416:  # 416 是已经下满了，那就是内容不对，走下面删掉
                raise
        if _sha256(target) != expected:
            target.unlink()
            raise ValueError(f"checksum mismatch: {target.name}")
    return target


def _sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        while block := file.read(1 << 20):
            digest.update(block)
    return digest.hexdigest()


def install_translator():
    from meeting_translate import cloud, machine

    target = machine.folder()
    target.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(target).free < TRANSLATOR_GB * 1_000_000_000:
        raise config.UserError(t("磁盘空间不够，请先腾出 {0} GB", TRANSLATOR_GB))
    downloads = target / ".downloads"
    downloads.mkdir(exist_ok=True)
    server, weights = (target / machine.PRESET[name] for name in ("server", "weights"))
    if not server.is_file():
        say(t("正在下载翻译程序（约 17 MB）"))
        with tempfile.TemporaryDirectory(dir=target, prefix=".new-") as stage:
            with tarfile.open(download(RUNTIME, downloads / "runtime.tar.gz")) as archive:
                archive.extractall(stage, filter="data")
            Path(stage, server.parent.name).rename(server.parent)
    if not weights.is_file():
        with progress(t("正在下载翻译模型（约 1350 MB）"), downloads):
            ready = download(WEIGHTS, downloads / weights.name)
        ready.rename(weights)
    say(t("正在试翻一句"))
    cfg = {"service_route": "free", "free_translator": "hymt", "language": "en", "target_language": "es"}
    try:
        machine.translate(cfg, ["Hello."])
    except Exception as exc:
        weights.rename(downloads / weights.name)  # 用不了就不算装好，下次重试不用再下载
        if isinstance(exc, cloud.PermanentError):
            raise config.UserError(str(exc)) from exc
        raise
    shutil.rmtree(downloads, ignore_errors=True)


def main(argv=None):
    global _JSON
    argv = sys.argv[1:] if argv is None else argv
    translator = "--translator" in argv
    _JSON = "--json" in argv
    os.umask(0o077)
    os.environ["HF_HUB_DISABLE_PROGRESS_BARS"] = "1"
    os.environ["HF_HUB_DISABLE_XET"] = "1"  # 走普通下载，断了可以接着下，进度也能算
    parent = config.local_packages().parent
    parent.mkdir(parents=True, exist_ok=True)
    with (parent / ".lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            say(t("已经在安装了，请等它完成"), "failed")
            return 2
        try:
            install_translator() if translator else install()
        except config.UserError as exc:
            say(t("没装成：{0}", exc), "failed")
            return 1
        except Exception as exc:
            config.log("local-install", config.describe(exc))
            say(t("没装成，请检查网络后重试。已下载的部分会接着用"), "failed")
            return 1
    say(t("本机翻译已装好") if translator else t("本机识别已装好"), "done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
