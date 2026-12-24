"""开会时随手记的话和标的重点，会后并进纪要。

应用往录音目录的 notes.jsonl 里逐行追加：{"at": 开始录音后的秒数, "text": "写的话"}。text 为空表示只标了重点。
存档后放在会议数据的 notes 里，格式一样。
"""

import bisect
import json
from pathlib import Path

from .quality import fmt_time

FILE = "notes.jsonl"
LIMIT = 500
CHARS = 2000


def read(directory):
    """最后一行可能没写完，读不懂的行跳过。"""
    try:
        raw = (Path(directory) / FILE).read_text(encoding="utf-8", errors="replace")
    except OSError:
        return []
    found = []
    for line in raw.splitlines():
        try:
            item = json.loads(line)
            at, text = float(item["at"]), item.get("text", "")
        except (ValueError, KeyError, TypeError, AttributeError):
            continue
        if 0 <= at < 1e6 and isinstance(text, str):  # NaN 和无穷大也会在这里被挡掉
            found.append({"at": round(at, 2), "text": " ".join(text.split())[:CHARS]})
    return sorted(found, key=lambda n: n["at"])[:LIMIT]


def write(directory, notes):
    body = "".join(json.dumps(n, ensure_ascii=False) + "\n" for n in notes)
    (Path(directory) / FILE).write_text(body, encoding="utf-8")


def _place(paras, at):
    """记的多半是刚听到的话，所以归到那一刻之前最后开口的那一段。"""
    return max(0, bisect.bisect_right([p["start"] for p in paras], at) - 1)


def beside(paras, notes):
    """写纪要时跟在对应那一段后面，返回 {第几段: 要加的行}。"""
    out = {}
    for n in notes if paras else ():
        line = f"（用户记了：{n['text']}）" if n["text"] else "（用户标了重点）"
        i = _place(paras, n["at"])
        out[i] = out.get(i, "") + "\n    " + line
    return out


def shown(meeting):
    """给人看的样子。只标了重点的，带上那一段说的话。时间用那一段的开头，点了能听到。"""
    paras, out = meeting["paragraphs"], []
    for n in meeting.get("notes", []):
        p = paras[_place(paras, n["at"])] if paras else {"start": n["at"], "text": ""}
        said = p.get("zh") or p["text"]
        quote = "" if n["text"] else said[:80] + ("…" if len(said) > 80 else "")
        stamp = fmt_time(p["start"])
        out.append({"start": p["start"], "time": stamp, "text": n["text"], "quote": quote})
    return out


def lines(meeting):
    """文件里「我的笔记」那一节。"""
    return [f"[{n['time']}] {n['text'] or '★ ' + n['quote']}" for n in shown(meeting)]
