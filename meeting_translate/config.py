"""Swift 和 Python 共用 defaults.json。路径相对于独立的数据目录解析。"""

import json
import os
import sys
import tempfile
import time
from pathlib import Path

from . import providers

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
        raise ValueError("config.json 顶层必须是对象")
    cfg = {**DEFAULT_CONFIG, "customer_glossaries": {}, **values}
    for key, default in DEFAULT_CONFIG.items():
        if not isinstance(cfg[key], type(default)) or (
            isinstance(default, str) and default and not cfg[key].strip()
        ):
            raise ValueError(f"配置项 {key} 无效")
    if not all(isinstance(v, str) for v in cfg["customer_glossaries"].values()):
        raise ValueError("词库内容必须是字符串")
    if not all(isinstance(v, str) for v in cfg["replacements"].values()):
        raise ValueError("改错词的对照表必须是字符串")
    if not all(isinstance(v, str) for v in cfg["exports"]):
        raise ValueError("导出格式必须是字符串列表")
    providers.validate(cfg)
    return cfg


def save_setting(key, value):
    """只改一项，其余原样保留。配置文件坏了就报错，不拿默认值盖掉。"""
    path = app_dir() / "config.json"
    values = json.loads(path.read_text(encoding="utf-8")) if path.exists() else {}
    if not isinstance(values, dict):
        raise ValueError("config.json 顶层必须是对象")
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
