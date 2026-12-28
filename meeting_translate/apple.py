"""Apple 的系统翻译（macOS 26 起），免费路线用它。文字不离开这台电脑，不用密钥。

真正干活的是 system-translate 小程序，打包时放在应用的 Contents/MacOS 里，实时字幕也用它。
"""

import json
import os
import platform
import subprocess
from pathlib import Path

from . import cloud, quality
from .config import UserError
from .i18n import t


class NotReady(UserError, cloud.PermanentError):
    """缺语言包、系统太旧或缺组件。重试没有用，要用户去处理。"""


def tool():
    """找不到小程序，或者系统太旧时返回 None。开发时用环境变量指定。"""
    path = (
        os.getenv("MEETING_TRANSLATE_TOOL")
        or Path(__file__).resolve().parents[3] / "MacOS/HearlateTranslate"
    )
    if not os.access(path, os.X_OK) or not Path(path).is_file():
        return None
    major = platform.mac_ver()[0].split(".")[0]
    return str(path) if major.isdigit() and int(major) >= 26 else None


def serve_checks(source, out):
    """实时字幕用的核对：一行一句译文，回一行要提醒的地方。和会后整理用同一套规则。"""
    for line in source:
        try:
            item = json.loads(line)
            paragraph = {"text": item["text"], "zh": item["zh"], "mt": "apple"}
            found = quality.warnings(
                paragraph, item.get("source_language", ""), item.get("target_language", "")
            )
            reply = {"id": item["id"], "warnings": [w for w in found.split("、") if w]}
        except (ValueError, KeyError, TypeError):
            continue
        out.write(json.dumps(reply, ensure_ascii=False) + "\n")
        out.flush()


def translate(texts, source, target):
    """按顺序翻几句。source 可以是 auto。

    每句返回 {"text": 译文, "source": 原文语言}，没翻成的是 {"error": 原因, "source": …}，
    原因是 not_installed、unsupported 或 failed。
    """
    if (path := tool()) is None:
        raise NotReady(t("免费路线的翻译需要 macOS 26 或更新的系统"))
    asked = "".join(
        json.dumps({"id": i, "source": source, "target": target, "text": text}, ensure_ascii=False)
        + "\n"
        for i, text in enumerate(texts)
    )
    done = subprocess.run(
        [path, "serve"],
        input=asked,
        capture_output=True,
        encoding="utf-8",
        timeout=60 + 5 * len(texts),
        check=False,
    )
    # 中途退出时，已经翻出来的照样用。输出按 \n 分行，译文里可能有别的换行符
    found = {}
    for line in done.stdout.split("\n"):
        try:
            item = json.loads(line)
            found[item["id"]] = item
        except (ValueError, KeyError, TypeError):
            continue
    if done.returncode and not found:
        raise ValueError(f"system translation exit {done.returncode}")
    return [found.get(i, {"error": "failed", "source": source}) for i in range(len(texts))]
