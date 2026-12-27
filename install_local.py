"""安装可选的本机识别：下载组件和 Whisper 模型，试认一遍，全部成功才启用。

设置窗口和 install.sh --with-local 都调用它。进度写到标准输出，每行一句，最后一行是结果。
"""

import fcntl
import json
import os
import shutil
import subprocess
import sys
import tempfile
import threading
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
from meeting_translate import config  # noqa: E402
from meeting_translate.i18n import t  # noqa: E402

NEED_GB = 6  # 组件和模型装好约 3 GB，下载和解压时还要留出余量
_JSON = False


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


def main(argv=None):
    global _JSON
    argv = sys.argv[1:] if argv is None else argv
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
            install()
        except config.UserError as exc:
            say(t("没装成：{0}", exc), "failed")
            return 1
        except Exception as exc:
            config.log("local-install", config.describe(exc))
            say(t("没装成，请检查网络后重试。已下载的部分会接着用"), "failed")
            return 1
    say(t("本机识别已装好"), "done")
    return 0


if __name__ == "__main__":
    sys.exit(main())
