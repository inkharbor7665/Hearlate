"""把会议导出成字幕、Markdown、表格等格式。"""

import csv
import io
import json

from . import i18n, notes, quality, records
from .config import UserValueError
from .i18n import t
from .quality import fmt_time

FORMATS = {
    "srt": "字幕.srt",
    "vtt": "字幕.vtt",
    "md": "会议记录.md",
    "csv": "全文.csv",
    "json": "会议记录.json",
    "txt": "双语全文.txt",
}
CUE_SECONDS = 7.0  # 一条字幕最长多久
CUE_CHARS = 90


def pick(p, mode):
    """mode 是 both、source 或 target。译文没翻出来或跟原文一样时只给一行。"""
    source = i18n.show_paragraph_text(p)
    target = "" if p.get("translation_failed") else i18n.show_paragraph_zh(p)
    if mode == "target":
        return [target or t("〔翻译待补〕")]
    if mode == "source" or not target or target == source:
        return [source]
    return [source, target]


def clock(seconds, mark):
    ms = max(0, round(seconds * 1000))
    return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d}{mark}{ms % 1000:03d}"


def chop(s, count):
    """把一段字切成差不多长的 count 份，尽量在标点或空格后断开。"""
    out = []
    while count > 1 and len(s) > 1:
        aim = max(1, round(len(s) / count))
        best = min(
            range(max(1, aim // 2), min(len(s), aim + aim // 2 + 1)),
            key=lambda i: (
                abs(i - aim)
                + (0 if s[i - 1] in ".?!。？！" else 4 if s[i - 1] in ",;:，；：、 " else 40)
            ),
        )
        out.append(s[:best].strip())
        s = s[best:]
        count -= 1
    return [*out, s.strip()] + [""] * (count - 1)


def cues(paras, mode):
    """一段发言可能有半分钟，切成适合看的短字幕，时间按字数分。"""
    out = []
    for p in paras:
        if p.get("unclear"):
            continue
        lines = pick(p, mode)
        seconds = max(0.5, p["end"] - p["start"])
        count = max(1, round(seconds / CUE_SECONDS), -(-max(map(len, lines)) // CUE_CHARS))
        pieces = [chop(line, count) for line in lines]
        for i in range(count):
            shown = [column[i] for column in pieces if column[i]]
            if shown:
                a, b = (p["start"] + seconds * k / count for k in (i, i + 1))
                out.append([a, b, i18n.speaker(p["speaker"]), shown])
    # 先切完所有发言再按毫秒排序。相同起点合为一条，保留两人的名字和完整文字。
    colon = "：" if i18n.is_zh() else ": "
    ordered = []
    for start, end, speaker, lines in sorted(out, key=lambda row: row[0]):
        start = max(0, round(start, 3))
        end = max(start + 0.001, round(end, 3))
        if ordered:
            last = ordered[-1]
            if last[0] == start:
                last[1] = max(last[1], end)
                last[3].extend([speaker + colon + lines[0], *lines[1:]])
                continue
            last[1] = min(last[1], start)
        ordered.append([start, end, speaker, list(lines)])
    return ordered


def srt(meeting, mode):
    colon = "：" if i18n.is_zh() else ": "
    return "\n".join(
        f"{i}\n{clock(a, ',')} --> {clock(b, ',')}\n{who}{colon}" + "\n".join(shown) + "\n"
        for i, (a, b, who, shown) in enumerate(cues(meeting["paragraphs"], mode), 1)
    )


def vtt(meeting, mode):
    def safe(s):
        return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")

    return "WEBVTT\n\n" + "\n".join(
        f"{clock(a, '.')} --> {clock(b, '.')}\n<v {safe(who)}>" + "\n".join(map(safe, shown)) + "\n"
        for a, b, who, shown in cues(meeting["paragraphs"], mode)
    )


def md(meeting, mode):
    src_lang, dst_lang = meeting.get("language", ""), meeting.get("target_language", "")
    head = [
        f"# {meeting['name'] or t('会议')}",
        "",
        f"- {t('日期：{0}', meeting['date_text'])}",
        f"- {t('时长：{0}', fmt_time(meeting['duration']))}",
    ]
    head.extend(f"- {line}" for line in records.gap_lines(meeting))
    if meeting.get("engine_note"):
        head.append(f"- {t('整理方式：{0}', meeting['engine_note'])}")
    body = []
    if mode == "both" and meeting.get("summary"):
        body += ["", i18n.summary_display(meeting["summary"].strip())]
    for name, lines in (
        ((t("话题"), records.outline(meeting)), (t("我的笔记"), notes.lines(meeting)))
        if mode == "both"
        else ()
    ):
        if lines:
            body += ["", f"## {name}", "", *(f"- {line}" for line in lines)]
    body += ["", f"## {t('全文')}", ""]
    for p in meeting["paragraphs"]:
        note = i18n.warnings_text(quality.warnings(p, src_lang, dst_lang))
        who = i18n.speaker(p["speaker"])
        body.append(f"**[{fmt_time(p['start'])}] {who}**" + (t("（{0}）", note) if note else ""))
        lines = pick(p, mode)
        body += ["", "> " + lines[0], "", lines[1], ""] if len(lines) == 2 else ["", lines[0], ""]
    return "\n".join(head + body).rstrip() + "\n"


def csv_text(meeting, mode):
    def cell(s):
        # 表格软件会把这些开头当公式执行，发言内容不可信
        return "'" + s if s[:1] in "=+-@\t\r" else s

    src_lang, dst_lang = meeting.get("language", ""), meeting.get("target_language", "")
    buf = io.StringIO()
    writer = csv.writer(buf)
    col_src, col_dst = t("原文"), t("译文")
    columns = {"both": [col_src, col_dst], "source": [col_src], "target": [col_dst]}[mode]
    writer.writerow([t("开始"), t("结束"), t("发言人"), *columns, t("备注")])
    for p in meeting["paragraphs"]:
        values = {col_src: i18n.show_paragraph_text(p), col_dst: pick(p, "target")[0]}
        writer.writerow(
            [
                clock(p["start"], "."),
                clock(p["end"], "."),
                cell(i18n.speaker(p["speaker"])),
                *(cell(values[c]) for c in columns),
                i18n.warnings_text(quality.warnings(p, src_lang, dst_lang)),
            ]
        )
    return "\ufeff" + buf.getvalue()  # 有这个标记 Excel 才不会把中文显示成乱码


def txt(meeting, mode):
    title = meeting["name"] or t("会议")
    if i18n.is_zh():
        out = [f"{title}　{meeting['date_text']}　时长 {fmt_time(meeting['duration'])}", ""]
        colon, indent = "：", "　　"
    else:
        out = [f"{title} | {meeting['date_text']} | {t('时长')} {fmt_time(meeting['duration'])}", ""]
        colon, indent = ": ", "    "
    out[1:1] = records.gap_lines(meeting)
    for p in meeting["paragraphs"]:
        first, *rest = pick(p, mode)
        out.append(f"[{fmt_time(p['start'])}] {i18n.speaker(p['speaker'])}{colon}{first}")
        out += [indent + line for line in rest]
    return "\n".join(out) + "\n"


def render(meeting, kind, mode="both"):
    if kind not in FORMATS:
        raise UserValueError(t("不支持的导出格式"))
    if mode not in ("both", "source", "target"):
        raise UserValueError(t("导出内容只能是 both、source 或 target"))
    if kind == "json" and mode != "both":
        # 单语分享只选必要字段，不带纪要、原始麦克风副本、笔记、发言人映射等。
        key = "zh" if mode == "target" else "text"
        rows = [
            {
                "start": p["start"],
                "end": p["end"],
                "speaker": i18n.speaker(p["speaker"]),
                key: pick(p, mode)[0],
            }
            for p in meeting["paragraphs"]
        ]
        return json.dumps({"paragraphs": rows}, ensure_ascii=False, indent=2) + "\n"
    if kind == "json":
        return json.dumps(meeting, ensure_ascii=False, indent=2) + "\n"
    return {"srt": srt, "vtt": vtt, "md": md, "csv": csv_text, "txt": txt}[kind](meeting, mode)
