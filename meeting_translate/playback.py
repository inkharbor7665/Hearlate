"""会议回听网页：单个 HTML 文件，不联网，跟录音放在一起就能用。样式和脚本在 playback.html。"""

import html
import json
import re
from pathlib import Path

from . import files, i18n, notes, quality, records
from .i18n import t
from .quality import NUMBER, STAMP, fmt_time


def _jump(m):
    parts = list(map(int, m[1].split(":")))
    sec = sum(x * 60**i for i, x in enumerate(reversed(parts)))
    return f'<button data-sec="{sec}">{m[1]}</button>'


def _numbers(s):
    return NUMBER.sub(r"<mark>\g<0></mark>", html.escape(s))


def page(meeting, second=None, audio=None):
    if second is None:
        dst = meeting.get("target_language", "zh-Hans")
        second = t("中文") if dst.startswith("zh") else t("译文")
    src_lang, dst_lang = meeting.get("language", ""), meeting.get("target_language", "")
    summary = []
    if gaps := records.gap_marks(meeting):
        summary.append(f"<h2><strong>{html.escape(t('录音缺失'))}</strong></h2>")
        for gap in gaps:
            before = max(0, gap["start"] - 2)
            summary.append(f'<p><button data-sec="{before}">{html.escape(gap["text"])}</button></p>')
    for line in meeting["summary"].splitlines():
        line = line.strip()
        if line.startswith("#"):
            summary.append("<h2>" + html.escape(line.lstrip("# ")) + "</h2>")
        elif line:
            shown_line = i18n.summary_display(line)
            text = html.escape(quality.box(re.sub(r"^[-*•]\s+", "", shown_line)))
            summary.append("<p>" + STAMP.sub(_jump, text) + "</p>")
    for name, lines in ((t("话题"), records.outline(meeting)), (t("我的笔记"), notes.lines(meeting))):
        if lines:
            summary.append(f"<h2>{html.escape(name)}</h2>")
            summary += ["<p>" + STAMP.sub(_jump, html.escape(line)) + "</p>" for line in lines]
    rows = []
    for p in meeting["paragraphs"]:
        stamp = STAMP.sub(_jump, "[" + fmt_time(p["start"]) + "]")
        note = i18n.warnings_text(quality.warnings(p, src_lang, dst_lang))
        who = i18n.speaker(p["speaker"])
        text_shown = i18n.show_paragraph_text(p)
        zh_shown = i18n.show_paragraph_zh(p)
        translated = zh_shown and zh_shown != text_shown
        sep = "　" if i18n.is_zh() else " · "
        rows.append(
            f'<article data-start="{p["start"]:.2f}">{stamp}{sep}{html.escape(who)}'
            + (f"{sep}<strong>{html.escape(note)}</strong>" if note else "")
            + f"<p{' class=src' if translated else ''}>{_numbers(text_shown)}</p>"
        )
        if translated:
            rows.append(f"<p>{_numbers(zh_shown)}</p>")
        if p.get("mic_original"):
            rows.append(
                f"<details><summary>{html.escape(t('查看去重前的麦克风转写'))}</summary>"
                + html.escape(p["mic_original"])
                + "</details>"
            )
        rows.append("</article>")
    title = meeting["name"] or t("会议")
    values = {
        "html_lang": i18n.html_lang(),
        "page_title": html.escape(t("{0}，会议回听", title)),
        "title": html.escape(title),
        "audio": html.escape(audio or files.name(files.AUDIO)),
        "find_placeholder": html.escape(t("在全文里查找，按 / 跳到这里")),
        "find_aria": html.escape(t("在全文里找")),
        "speed_label": html.escape(t("速度")),
        "follow_label": html.escape(t("跟着录音滚动")),
        "hint_text": html.escape(
            t("点时间回听，空格播放或暂停，左右键退进 5 秒。录音与本页需放在同一文件夹。")
        ),
        "transcript_heading": html.escape(t("原文与{0}", second)),
        "lost_text": json.dumps(
            t("没找到录音，可能已经移走。点时间会跳到那一段文字。"), ensure_ascii=False
        ),
        "play_error_text": json.dumps(
            t("请检查同一文件夹内的录音文件，或点击播放键。"), ensure_ascii=False
        ),
        "count_one": json.dumps(t("1 段"), ensure_ascii=False),
        "count_many": json.dumps(t("{0} 段"), ensure_ascii=False),
        "summary": "\n".join(summary),
        "paragraphs": "\n".join(rows),
    }
    template = Path(__file__).with_name("playback.html").read_text(encoding="utf-8")
    # 一次填完：会议内容里碰巧出现的 {{…}} 不会被再替换
    return re.sub(r"\{\{(\w+)\}\}", lambda m: values[m[1]], template)
