"""Swift 和 Python 共用 defaults.json。路径相对于独立的数据目录解析。"""

import contextlib
import fcntl
import json
import os
import re
import shutil
import sys
import tempfile
import time
from pathlib import Path

from . import i18n, providers
from .i18n import t

DEFAULT_CONFIG = json.loads(Path(__file__).with_name("defaults.json").read_text(encoding="utf-8"))


def app_dir() -> Path:
    base = os.getenv("MEETING_HOME") or "~/Library/Application Support/Hearlate"
    return Path(base).expanduser().absolute()


def data_path(value: str) -> Path:
    return app_dir() / Path(value).expanduser()


def load_config() -> dict:
    path = app_dir() / "config.json"
    values = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
    if not isinstance(values, dict):
        raise UserValueError(t("config.json 顶层必须是对象"))
    cfg = {**DEFAULT_CONFIG, "customer_glossaries": {}, **values}
    for key, default in DEFAULT_CONFIG.items():
        if key == "ui_language":
            # 界面语言无效或留空时按 auto 处理，不能因此打不开应用
            cfg[key] = i18n.normalize_setting(cfg[key])
            continue
        if not isinstance(cfg[key], type(default)) or (
            isinstance(default, str) and default and not cfg[key].strip()
        ):
            raise UserValueError(t("配置项 {0} 无效", key))
    if not all(isinstance(v, str) for v in cfg["customer_glossaries"].values()):
        raise UserValueError(t("词库内容必须是字符串"))
    if not all(isinstance(v, str) for v in cfg["replacements"].values()):
        raise UserValueError(t("改错词的对照表必须是字符串"))
    if not all(isinstance(v, str) for v in cfg["exports"]):
        raise UserValueError(t("导出格式必须是字符串列表"))
    if providers.free_route(cfg):  # 只改这次读到的值，不写回文件，换回来时原来的选择还在
        cfg.update(live_asr="system", final_asr="system", fallback_provider="")
    providers.validate(cfg)
    return cfg


def init_first_run():
    """全新安装时写下默认语言和推荐的服务商，免得有了第一场会议后又变回跟随系统。和 Swift 的 initLanguagesIfFirstLaunch 一致。"""
    if not i18n.is_new_install():
        return
    from . import system

    values = {
        "ui_language": "zh-Hans",
        "target_language": "zh-Hans",
        "choose_language": True,
        "live_asr": "openai",
        "final_asr": "openai",
        "chat_provider": "openai",
        "service_route": "free" if system.tool() else "own_keys",
    }
    try:
        app_dir().mkdir(parents=True, exist_ok=True)
        atomic_json(app_dir() / "config.json", values)
    except OSError as exc:
        log("app", f"first-run config not written: {describe(exc)}")


def save_setting(key, value):
    """只改一项，其余原样保留。配置文件坏了就报错，不拿默认值盖掉。"""
    path = app_dir() / "config.json"
    values = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
    if not isinstance(values, dict):
        raise UserValueError(t("config.json 顶层必须是对象"))
    path.parent.mkdir(parents=True, exist_ok=True)
    atomic_json(path, {**values, key: value})


def local_packages() -> Path:
    """在设置里安装的本机识别组件。组件跟 Python 版本绑定，目录名带上版本，升级后不会混用。"""
    return app_dir() / "local-asr" / f"python{sys.version_info[0]}.{sys.version_info[1]}"


def use_local_packages():
    """入口脚本在导入 NumPy 之前调用，让本机识别用上自己那套依赖。"""
    if (folder := local_packages()).is_dir():
        sys.path.insert(0, str(folder))


def output_dir(cfg) -> Path:
    return data_path(os.getenv("MEETING_OUTPUT_DIR") or cfg["output_dir"])


def log(name, msg):
    folder = data_path(os.getenv("MEETING_LOG_DIR") or "Logs")
    folder.mkdir(parents=True, exist_ok=True)
    with (folder / f"{name}.log").open("a", encoding="utf-8") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")


def report(msg):
    log("finalize", msg)
    print(msg, flush=True)


class UserError(RuntimeError):
    """错误说明可以直接给用户看，不含会议内容和服务返回的正文。"""

    user_facing = True


class UserValueError(ValueError):
    """面向用户的参数或配置校验错误，继承 ValueError 兼容现有调用方。"""

    user_facing = True


class UserFileNotFoundError(FileNotFoundError):
    """面向用户的缺文件错误，继承 FileNotFoundError 兼容现有调用方。"""

    user_facing = True


def describe(exc):
    """写进日志的错误说明：错误类型加错误码。不写服务返回的正文，里面可能有会议内容。"""
    name = type(exc).__name__
    if isinstance(status := getattr(exc, "status", None), int):
        return f"{name} HTTP {status}"
    if isinstance(reason := getattr(exc, "reason", None), BaseException):
        return f"{name} {describe(reason)}"
    for field in ("errno", "returncode"):
        if isinstance(number := getattr(exc, field, None), int):
            return f"{name} {field} {number}"
    return name


def atomic_json(path, data):
    tmp = None
    try:
        with tempfile.NamedTemporaryFile(
            mode="w", dir=Path(path).parent, encoding="utf-8", delete=False
        ) as f:
            tmp = Path(f.name)
            json.dump(data, f, ensure_ascii=False, indent=2)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        os.replace(tmp, path)
    finally:
        if tmp:
            tmp.unlink(missing_ok=True)


# ---------------------------------------------------------------- 临时文件夹

_LEFTOVER = re.compile(r"\.(meeting|redo|import)-[a-z0-9_]{8}")


@contextlib.contextmanager
def workspace(parent, kind):
    """在 parent 里开一个临时文件夹，用完就删。kind 是 meeting、redo 或 import。

    里面有会议文字，可能还有录音。中途断电或被强制退出时来不及删，所以每次开工先清掉以前留下的。
    """
    clear_leftovers(parent)
    with tempfile.TemporaryDirectory(dir=parent, prefix=f".{kind}-") as folder:
        handle = os.open(folder, os.O_RDONLY)
        try:
            with contextlib.suppress(OSError):  # 有的网络盘不支持加锁
                fcntl.flock(handle, fcntl.LOCK_EX)
            yield folder
        finally:
            os.close(handle)


def clear_leftovers(parent, age=3600):
    """只删自己开的临时文件夹：名字对得上、放了一小时以上，而且没有程序占着。"""
    for folder in Path(parent).iterdir():
        try:
            if not _LEFTOVER.fullmatch(folder.name) or folder.is_symlink() or not folder.is_dir():
                continue
            if time.time() - folder.stat().st_mtime < age:
                continue
            handle = os.open(folder, os.O_RDONLY)
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)  # 占着的会在这里报错
                shutil.rmtree(folder)
            finally:
                os.close(handle)
        except OSError as exc:
            log("app", f"leftover not removed: {describe(exc)}")
