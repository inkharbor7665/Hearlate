"""存档里的会议数据。

每个存档文件夹有一份「会议数据.json」（文件名跟随界面语言，见 files.py），存原始的分段、译文和纪要。Word、网页、字幕都由它生成，
改名、重写纪要、换译文语言时重新生成一遍就行。旧存档没有这份文件，从「全文.txt」里读出能读的部分。
"""

import contextlib
import datetime as dt
import fcntl
import json
import math
import os
import re
import time
from pathlib import Path

from . import files, i18n, notes, quality
from .config import UserFileNotFoundError, UserValueError, atomic_json, load_config, output_dir
from .i18n import t

VERSION = 1
KEEP = ("start", "end", "speaker", "text", "zh", "unclear", "uncertain", "translation_failed")
KEEP += ("mic_original", "mt")  # mt 是本机翻译的记号，决定要不要核对折扣和付款条件


def build(meta, paras, summary, started, duration):
    return {
        "version": VERSION,
        "name": meta.get("name") or "",
        "source": meta.get("source", ""),  # 空的是线上会议，import 是导入的文件，room 是线下会议
        "original": meta.get("original", ""),  # 导入的文件原来叫什么，不带路径
        "started": started.isoformat(timespec="seconds"),
        "date_text": meta["date_text"],
        "duration": round(duration, 2),
        "language": meta.get("language", "auto"),
        "target_language": meta.get("target_language", "zh-Hans"),
        "engine_note": meta.get("engine_note", ""),
        "note": meta.get("note", ""),
        "template": meta.get("template", "general"),
        "speakers": meta.get("speakers", {}),
        "usage": meta.get("usage", {}),
        "recording_gaps": meta.get("recording_gaps", {}),
        "summary": summary,
        "notes": meta.get("notes", []),
        "paragraphs": [{k: p[k] for k in KEEP if k in p} for p in paras],
    }


def gap_marks(meeting):
    """保留原始起止秒数，显示时向外取整。缺口可能在录音结束处，不能按音频长度截断。"""
    tracks = meeting.get("recording_gaps")
    if not isinstance(tracks, dict) or not tracks:
        return []
    marks = []
    for key, label in (("mic", t("麦克风")), ("system", t("电脑里的声音"))):
        ranges = tracks.get(key)
        if not isinstance(ranges, list):
            continue
        for pair in ranges:
            if not isinstance(pair, list) or len(pair) != 2:
                continue
            start, end = pair
            if not all(type(n) in (float, int) and 0 <= n < 10**9 for n in pair) or start >= end:
                continue
            text = f"{label}  {quality.fmt_time(start)}–{quality.fmt_time(math.ceil(end))}"
            marks.append({"start": start, "text": text})
    return sorted(marks, key=lambda item: item["start"])


def gap_lines(meeting):
    return [f"{t('录音缺失')} · {mark['text']}" for mark in gap_marks(meeting)]


def shown(meeting):
    """把用户改过的发言人名字套上去，给人看的文件都用这一份。"""
    names = {k: v for k, v in meeting.get("speakers", {}).items() if v}
    if not names:
        return meeting
    paras = [{**p, "speaker": names.get(p["speaker"], p["speaker"])} for p in meeting["paragraphs"]]
    summary = rename(meeting.get("summary", ""), names)
    chapters = [{**c, "title": rename(c["title"], names)} for c in meeting.get("chapters", [])]
    return {**meeting, "paragraphs": paras, "summary": summary, "chapters": chapters}


def rename(text, names):
    """纪要里也换名字。一次换完，避免甲改成乙、乙又改成丙。长的先换，「对方 10」不会被当成「对方 1」。"""
    if not names:
        return text
    pattern = "|".join(re.escape(k) for k in sorted(names, key=len, reverse=True) if k != "我")
    return re.sub(f"(?:{pattern})(?!\\d)", lambda m: names[m[0]], text) if pattern else text


def save(folder, meeting, lang=None):
    atomic_json(Path(folder) / files.name(files.DATA, lang or files.language(folder)), meeting)


def seconds(stamp):
    return float(sum(int(x) * 60**i for i, x in enumerate(reversed(stamp.split(":")))))


_LINE = re.compile(r"^\[(\d{1,3}:\d{2}(?::\d{2})?)\] ([^：]{1,40})：(.*)$")
_LINE_ALT = re.compile(r"^\[(\d{1,3}:\d{2}(?::\d{2})?)\] (.{1,40}?): (.*)$")  # 中文以外的界面写的
_DATE_TEXT = re.compile(r"\d{4}-\d{2}-\d{2} \d{2}:\d{2}")
_TRAILING_TIME = re.compile(r"(\d{1,3}:\d{2}(?::\d{2})?)\s*$")


def _from_text(folder, text):
    """旧存档：全文.txt 第一行是「名称　日期　时长」（或「名称 | 日期 | Duration」），之后每段一行原文、一行缩进的译文。

    两种写法的冒号和缩进不同，按第一行认定是哪种。名字和原话里都可能有另一种冒号，不能逐行猜。
    """
    lines = text.read_text(encoding="utf-8").splitlines()
    first = lines[0] if lines else ""
    zh_head = first.split("　") if first else []
    alt_head = first.rsplit(" | ", 2) if first else []
    pattern, indent, warning = _LINE, "　　", r"　　【"
    if len(zh_head) >= 3 and _DATE_TEXT.fullmatch(zh_head[-2]):
        name, date, dur_field = "　".join(zh_head[:-2]), zh_head[-2], zh_head[-1]
    elif len(alt_head) == 3 and _DATE_TEXT.fullmatch(alt_head[1]):
        name, date, dur_field = alt_head[0], alt_head[1], alt_head[2]
        pattern, indent, warning = _LINE_ALT, "    ", r"    \[.*\]$"
    elif len(zh_head) >= 3:
        name, date, dur_field = "　".join(zh_head[:-2]), zh_head[-2], zh_head[-1]
    else:
        name, date, dur_field = folder.name, "", ""
    paras = []
    for line in lines[1:]:
        if m := pattern.match(line):
            paras.append({"start": seconds(m[1]), "end": 0.0, "speaker": m[2], "text": m[3], "zh": ""})
        elif line.startswith(indent) and paras and not re.match(warning, line):
            paras[-1]["zh"] = line.strip()
    for p, after in zip(paras, [*paras[1:], None], strict=True):
        p["end"] = max(p["start"] + 0.5, after["start"] if after else p["start"] + 5)
        p["zh"] = p["zh"] or p["text"]
    dur_match = _TRAILING_TIME.search(dur_field)
    return {
        "version": 0,
        "name": name,
        "started": date.replace(" ", "T") + ":00" if date else "",
        "date_text": date,
        "duration": seconds(dur_match[1]) if dur_match else 0.0,
        "language": "auto",
        "target_language": "zh-Hans",
        "engine_note": "",
        "note": "",
        "template": "general",
        "speakers": {},
        "summary": "",
        "paragraphs": paras,
    }


def load(folder):
    folder = Path(folder)
    if path := files.find(folder, files.DATA):
        data = json.loads(path.read_text(encoding="utf-8"))
        if not isinstance(data, dict) or not isinstance(data.get("paragraphs"), list):
            raise UserValueError(t("会议数据损坏"))
        if data.get("version", 0) > VERSION:
            raise UserValueError(t("这份记录由更新版本的 Hearlate 生成，请先升级"))
        return data
    if text := files.find(folder, files.TEXT):
        return _from_text(folder, text)
    raise UserFileNotFoundError(t("这个文件夹里没有会议记录"))


@contextlib.contextmanager
def editing(folder):
    """改一场会议时先占住，免得两处同时改，后写的盖掉先写的。读出来、改、写回去都要在里面。"""
    handle = os.open(folder, os.O_RDONLY)
    try:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield
    finally:
        os.close(handle)  # 关掉就放开了


def locate(folder):
    """只处理存档目录下的会议文件夹，不碰别处的文件。"""
    path = Path(folder)
    base = output_dir(load_config()).resolve()
    if path.is_symlink() or not path.is_dir() or path.resolve().parent != base:
        raise UserValueError(t("找不到这场会议的存档"))
    return path.resolve()


def brief(folder, meeting):
    audio = files.find(folder, files.AUDIO)
    return {
        "folder": str(folder),
        "name": meeting["name"] or folder.name,
        "started": meeting["started"],
        "duration": meeting["duration"],
        "language": meeting["language"],
        "target_language": meeting["target_language"],
        "has_summary": bool(meeting["summary"]) or files.find(folder, files.SUMMARY) is not None,
        "has_audio": audio is not None,
        "audio": audio.name if audio else "",  # 文件名跟随界面语言，界面照这个名字去打开
        "note": meeting["note"],
    }


def when(started):
    """开始时间换成秒数再比。每场会议存的是当时所在时区的时间，人换了时区以后不能直接按文字比。"""
    try:
        return dt.datetime.fromisoformat(started.replace("Z", "+00:00")).timestamp()
    except (ValueError, OverflowError, OSError):
        return 0.0  # 很早的存档可能没有时间


def days_ago(days):
    return time.time() - days * 86400


def every():
    """列出全部存档，新的在前。读不出来的跳过，不让一份坏文件挡住整个列表。"""
    base = output_dir(load_config())
    found = []
    if base.is_dir():
        for folder in base.iterdir():
            if folder.name.startswith(".") or folder.is_symlink() or not folder.is_dir():
                continue
            try:
                found.append((folder.resolve(), load(folder)))
            except (OSError, ValueError, KeyError, IndexError, TypeError):
                continue
    return sorted(found, key=lambda item: when(item[1]["started"]), reverse=True)


def search(query, limit=100):
    """每个词都要出现在同一段里，不分大小写。"""
    words = query.casefold().split()
    hits = []
    if not words:
        return hits

    def match(*texts):
        whole = "\n".join(texts).casefold()
        return all(w in whole for w in words)

    for folder, raw in every():
        meeting = shown(raw)
        base = {"folder": str(folder), "name": meeting["name"] or folder.name}
        base["started"] = meeting["started"]
        blank = {"start": None, "speaker": "", "zh": ""}
        if match(base["name"]):
            hits.append({**base, **blank, "text": base["name"], "where": "name"})
        for line in meeting["summary"].splitlines():
            if match(line):
                text = i18n.summary_display(quality.box(line.lstrip("#- ").strip()))
                hits.append({**base, **blank, "text": text, "where": "summary"})
        for c in meeting.get("chapters", []):
            if match(c["title"]):
                own = {"start": c["start"], "text": c["title"], "where": "chapter"}
                hits.append({**base, **blank, **own})
        for n in notes.shown(meeting):
            if match(n["text"]):
                own = {"start": n["start"], "text": n["text"], "where": "note"}
                hits.append({**base, **blank, **own})
        for p in meeting["paragraphs"]:
            if match(p["text"], p.get("zh", ""), p["speaker"]):
                hits.append(
                    {
                        **base,
                        "start": p["start"],
                        "speaker": p["speaker"],
                        "text": p["text"],
                        "zh": p.get("zh", ""),
                        "where": "text",
                    }
                )
        if len(hits) >= limit:
            break
    return hits[:limit]


def talk(meeting):
    """各人说了多久，说得多的在前。旧存档没有每段的结束时间，算不出来。"""
    total = {}
    for p in shown(meeting)["paragraphs"] if meeting.get("version") else ():
        total[p["speaker"]] = total.get(p["speaker"], 0) + max(0, p["end"] - p["start"])
    whole = sum(total.values())
    return [
        {"speaker": who, "seconds": round(s, 1), "share": round(s / whole, 3)}
        for who, s in sorted(total.items(), key=lambda x: -x[1])
        if s
    ]


def outline(meeting):
    """文件里「话题」那一节。"""
    return [f"[{quality.fmt_time(c['start'])}] {c['title']}" for c in meeting.get("chapters", [])]


def legend(meeting):
    """说明各个称呼是谁。"""
    who = " ".join(p["speaker"] for p in meeting["paragraphs"])
    told = {
        "对方": t("「对方」是电脑里播放的声音"),
        "我": t("「我」是麦克风"),
        "现场": t("「现场」是麦克风听到的几个人"),
        "发言人": t("不同编号是不同的人，由语音识别区分，可能分错"),
    }
    found = [text for key, text in told.items() if key in who]
    return t("{0}。", t("，").join(found)) if found else ""


def stamps(meeting):
    return {quality.fmt_time(p["start"]) for p in meeting["paragraphs"]}
