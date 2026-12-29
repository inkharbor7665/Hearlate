"""改错词：语音识别老是认错的名字，按用户给的对照表换成对的。实时字幕（LiveSpeech.swift）用同样的规则。"""

import json
import re
from pathlib import Path


def _key(s):
    return " ".join(s.split()).casefold()


def compile_table(table):
    """返回一个替换函数。不分大小写；英文只换整个词，「art」不会改到「start」里去。"""
    known = {_key(k): v.strip() for k, v in table.items() if k.strip()}
    if not known:
        return lambda text: text

    def pattern(key):
        body = r"\s+".join(map(re.escape, key.split()))
        left = r"(?<![A-Za-z0-9])" if key[0].isascii() and key[0].isalnum() else ""
        right = r"(?![A-Za-z0-9])" if key[-1].isascii() and key[-1].isalnum() else ""
        return left + body + right

    # 长的先换；一次换完，换出来的字不会被别的规则再换一遍
    whole = re.compile("|".join(pattern(k) for k in sorted(known, key=len, reverse=True)), re.IGNORECASE)
    return lambda text: whole.sub(lambda m: known.get(_key(m[0]), m[0]), text)


def read_session_fixes(directory):
    """读取会议进行中 AI 自动纠错记录下来的专有名词对照表（live_fixes.json）。"""
    path = Path(directory) / "live_fixes.json"
    if not path.is_file():
        return {}
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict):
            return {}
        return {
            str(k).strip(): str(v).strip()
            for k, v in data.items()
            if isinstance(k, str)
            and isinstance(v, str)
            and k.strip()
            and v.strip()
            and k.strip() != v.strip()
        }
    except (OSError, ValueError):
        return {}
