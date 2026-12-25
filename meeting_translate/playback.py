"""会议回听网页：单个 HTML 文件，不联网，跟录音放在一起就能用。样式和脚本在 playback.html。"""

import html
import re
from pathlib import Path

from . import notes, quality, records
from .quality import NUMBER, STAMP, fmt_time


def _jump(m):
    parts = list(map(int, m[1].split(":")))
    sec = sum(x * 60**i for i, x in enumerate(reversed(parts)))
    return f'<button data-sec="{sec}">{m[1]}</button>'


def _numbers(s):
    return NUMBER.sub(r"<mark>\g<0></mark>", html.escape(s))


def page(meeting, second="中文"):
    summary = []
    for line in meeting["summary"].splitlines():
        line = line.strip()
        if line.startswith("#"):
            summary.append("<h2>" + html.escape(line.lstrip("# ")) + "</h2>")
        elif line:
            text = html.escape(quality.box(re.sub(r"^[-*•]\s+", "", line)))
            summary.append("<p>" + STAMP.sub(_jump, text) + "</p>")
    for name, lines in (("话题", records.outline(meeting)), ("我的笔记", notes.lines(meeting))):
        if lines:
            summary.append(f"<h2>{name}</h2>")
            summary += ["<p>" + STAMP.sub(_jump, html.escape(line)) + "</p>" for line in lines]
    rows = []
    for p in meeting["paragraphs"]:
        stamp = STAMP.sub(_jump, "[" + fmt_time(p["start"]) + "]")
        note = quality.warnings(p)
        translated = p.get("zh") and p["zh"] != p["text"]
        rows.append(
            f'<article data-start="{p["start"]:.2f}">{stamp}　{html.escape(p["speaker"])}'
            + (f"　<strong>{note}</strong>" if note else "")
            + f"<p{' class=src' if translated else ''}>{_numbers(p['text'])}</p>"
        )
        if translated:
            rows.append(f"<p>{_numbers(p['zh'])}</p>")
        if p.get("mic_original"):
            rows.append(
                "<details><summary>查看去重前的麦克风转写</summary>"
                + html.escape(p["mic_original"])
                + "</details>"
            )
        rows.append("</article>")
    values = {
        "title": html.escape(meeting["name"] or "会议"),
        "second": html.escape(second),
        "summary": "\n".join(summary),
        "paragraphs": "\n".join(rows),
    }
    template = Path(__file__).with_name("playback.html").read_text(encoding="utf-8")
    # 一次填完：会议内容里碰巧出现的 {{…}} 不会被再替换
    return re.sub(r"\{\{(\w+)\}\}", lambda m: values[m[1]], template)
