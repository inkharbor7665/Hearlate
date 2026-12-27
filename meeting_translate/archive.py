"""生成双语文本、Word 文件、回听页面和经校验的双声道录音。"""

import datetime as dt
import errno
import hashlib
import html
import os
import re
import shutil
import subprocess
import tempfile
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

from . import exports, i18n, notes, playback, quality, records
from .audio import AFCONVERT, AFINFO, SR, wav_samples
from .config import UserValueError, app_dir, data_path, describe, load_config, output_dir, workspace
from .config import report as log
from .i18n import t
from .quality import fmt_time

STYLE = """<style>
body { font-family: 'PingFang SC', 'Helvetica Neue', sans-serif; font-size: 12pt; }
h1 { font-size: 18pt; } h2 { font-size: 14pt; margin-top: 14pt; }
.meta { color: #555555; font-size: 10pt; }
.who { font-weight: bold; margin-top: 10pt; margin-bottom: 0pt; }
.them { color: #1F4E79; } .me { color: #7F4F00; }
.src { color: #555555; margin-top: 2pt; margin-bottom: 0pt; }
.zh { margin-top: 2pt; margin-bottom: 0pt; }
</style>"""


def md_to_html(md):
    out = []
    in_list = False
    for line in md.splitlines():
        s = line.strip()
        if not s:
            continue
        if s.startswith("## "):
            if in_list:
                out.append("</ul>")
                in_list = False
            out.append(f"<h2>{html.escape(s[3:])}</h2>")
        elif s.startswith(("- ", "* ", "• ")):
            if not in_list:
                out.append("<ul>")
                in_list = True
            out.append(f"<li>{html.escape(quality.box(s[2:].strip()))}</li>")
        else:
            if in_list:
                out.append("</ul>")
                in_list = False
            out.append(f"<p>{html.escape(s.lstrip('#').strip())}</p>")
    if in_list:
        out.append("</ul>")
    return "\n".join(out)


def to_docx(html_text, path):
    tmp = path[:-5] + ".html"
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(html_text)
    r = subprocess.run(
        ["/usr/bin/textutil", "-convert", "docx", "-inputencoding", "UTF-8", "-output", path, tmp],
        check=False,
        capture_output=True,
        text=True,
    )
    os.remove(tmp)
    if r.returncode != 0 or not os.path.exists(path):
        raise RuntimeError(t("生成 Word 失败：{0}", r.stderr[:200]))


def write_documents(meeting, folder, formats=()):
    """由会议数据生成给人看的全部文件，不含录音。"""
    os.makedirs(folder, exist_ok=True)
    records.save(folder, meeting)
    view = records.shown(meeting)
    meta, paras, summary = view, view["paragraphs"], view["summary"]
    duration = view["duration"]
    src_lang = meta.get("language", "")
    dst_lang = view.get("target_language", "zh-Hans")
    target = i18n.language_name(dst_lang)
    second_file = "中文" if dst_lang.startswith("zh") else "译文"  # 磁盘文件名固定不变
    second = t("中文") if dst_lang.startswith("zh") else t("译文")
    title = meta.get("name") or t("会议")
    info = (
        t(
            "日期：{0}　时长：{1}　会议语言：{2}　译文：{3}",
            meta["date_text"],
            fmt_time(duration),
            html.escape(i18n.language_name(src_lang)),
            html.escape(target),
        )
        + "<br>"
        + t(
            "由 Hearlate 自动整理：{0}。语音识别会认错词，重要内容请对照录音。",
            html.escape(meta.get("engine_note", "")),
        )
    )
    note_shown = i18n.note_display(meta.get("note", ""))
    if note_shown:
        info += "<br>" + html.escape(note_shown)
    gap_lines = records.gap_lines(view)
    for line in gap_lines:
        info += "<br>" + html.escape(line)

    # 纪要。生成 Word 要靠系统工具，一份约半秒，两份同时做
    words = []

    def section(name, lines):
        items = "".join(f"<li>{html.escape(line)}</li>" for line in lines)
        return f"<h2>{html.escape(name)}</h2><ul>{items}</ul>" if items else ""

    if summary:
        summary_shown = i18n.summary_display(summary)
        doc = (
            f"<html><head><meta charset='utf-8'>{STYLE}</head><body>"
            f"<h1>{html.escape(t('{0} 会议纪要', title))}</h1><p class='meta'>{info}</p>{md_to_html(summary_shown)}"
            + section(t("话题"), records.outline(view))
            + section(t("我的笔记"), notes.lines(view))
            + "</body></html>"
        )
        words.append((doc, os.path.join(folder, "会议纪要.docx")))

    # 全文
    body = []
    for p, raw in zip(paras, meeting["paragraphs"], strict=True):
        cls = "me" if raw["speaker"] == "我" else "them"
        who = i18n.speaker(p["speaker"])
        warn = i18n.warnings_text(quality.warnings(p, src_lang, dst_lang))
        warn_part = (
            f"　{html.escape(warn)}" if i18n.is_zh() else (f" — {html.escape(warn)}" if warn else "")
        )
        body.append(f"<p class='who {cls}'>[{fmt_time(p['start'])}] {html.escape(who)}{warn_part}</p>")
        text_shown = i18n.show_paragraph_text(p)
        zh_shown = i18n.show_paragraph_zh(p)
        if zh_shown and zh_shown != text_shown:
            body.append(f"<p class='src'>{html.escape(text_shown)}</p>")
            body.append(f"<p class='zh'>{html.escape(zh_shown)}</p>")
        else:
            body.append(f"<p class='zh'>{html.escape(text_shown)}</p>")
    doc = (
        f"<html><head><meta charset='utf-8'>{STYLE}</head><body>"
        f"<h1>{html.escape(t('{0} 全文（原文与{1}）', title, second))}</h1><p class='meta'>{info}<br>"
        f"{html.escape(records.legend(meeting))}</p>{''.join(body)}</body></html>"
    )
    words.append((doc, os.path.join(folder, f"全文_原文与{second_file}.docx")))
    with ThreadPoolExecutor(2) as pool:
        list(pool.map(to_docx, *zip(*words, strict=True)))

    # 给以后 AI 读的纯文本版
    with open(os.path.join(folder, "全文.txt"), "w", encoding="utf-8") as f:
        if i18n.is_zh():
            f.write(f"{title}　{meta['date_text']}　时长 {fmt_time(duration)}\n")
        else:
            f.write(f"{title} | {meta['date_text']} | {t('时长')} {fmt_time(duration)}\n")
        if note_shown:
            f.write(note_shown + "\n")
        for line in gap_lines:
            f.write(line + "\n")
        f.write("\n")
        for p in paras:
            who = i18n.speaker(p["speaker"])
            text_shown = i18n.show_paragraph_text(p)
            zh_shown = i18n.show_paragraph_zh(p)
            warn = i18n.warnings_text(quality.warnings(p, src_lang, dst_lang))
            if i18n.is_zh():
                f.write(f"[{fmt_time(p['start'])}] {who}：{text_shown}\n")
                if warn:
                    f.write("　　【" + warn + "】\n")
                if zh_shown and zh_shown != text_shown:
                    f.write(f"　　{zh_shown}\n")
            else:
                f.write(f"[{fmt_time(p['start'])}] {who}: {text_shown}\n")
                if warn:
                    f.write(f"    [{warn}]\n")
                if zh_shown and zh_shown != text_shown:
                    f.write(f"    {zh_shown}\n")

    with open(os.path.join(folder, "会议回听.html"), "w", encoding="utf-8") as f:
        f.write(playback.page(view, second))
    for kind in formats:
        if kind in exports.FORMATS:
            path = Path(folder, exports.FORMATS[kind])
            path.write_text(exports.render(view, kind), encoding="utf-8", newline="")


def write_outputs(meta, paras, summary, rec_dir, folder, duration, started, formats=()):
    write_documents(records.build(meta, paras, summary, started, duration), folder, formats)
    export_audio(rec_dir, os.path.join(folder, "录音.m4a"))


def rewrite(folder, meeting, formats=()):
    """改名、换纪要或换译文后重新生成文件。先在旁边写好再替换，中途失败不影响原来的。"""
    folder = Path(folder)
    with workspace(folder.parent, "meeting") as stage:
        write_documents(meeting, stage, formats)
        copy_note(folder, meeting)
        written = data.stat().st_mtime if (data := folder / records.DATA).is_file() else None
        for item in sorted(Path(stage).iterdir(), key=lambda f: f.name == records.DATA):
            keep_edited(folder / item.name, written)
            item.replace(folder / item.name)


def copy_note(folder, meeting):
    """在笔记文件夹（比如 Obsidian 的库）里也放一份 Markdown。放不进去不影响存档。

    文件名跟存档文件夹一样，重写纪要时会更新同一份。在笔记里改过的不覆盖，挪走或删掉的不再放回去。
    """
    target = load_config()["notes_dir"].strip()
    if not target:
        return
    note = data_path(target) / f"{Path(folder).name}.md"
    text = exports.render(records.shown(meeting), "md")
    mark = Path(folder) / ".note"  # 上次放在哪、内容的指纹
    tmp = note.with_name(f".{note.name}.tmp")
    try:
        last = mark.read_text(encoding="utf-8").split("\n") if mark.is_file() else ["", ""]
        now = hashlib.sha256(note.read_bytes()).hexdigest() if note.exists() else ""
        if (now or last[1] == str(note)) and now != last[0]:
            log("note was edited or moved, left as is")
            return
        if not note.parent.is_dir():
            raise FileNotFoundError(errno.ENOENT, "notes folder is missing")
        tmp.write_text(text, encoding="utf-8")
        tmp.replace(note)
        mark.write_text(f"{hashlib.sha256(text.encode()).hexdigest()}\n{note}", encoding="utf-8")
    except OSError as exc:
        log(f"note not saved: {describe(exc)}")


def keep_edited(path, written):
    """用户在 Word 里改过的文件先另存一份，不能被重新生成的盖掉。"""
    if path.suffix != ".docx" or not path.is_file():
        return
    if written is not None and path.stat().st_mtime <= written + 5:
        return
    index = 1
    while (copy := path.with_name(f"{path.stem}（改过的{index if index > 1 else ''}）.docx")).exists():
        index += 1
    path.rename(copy)


def export_audio(rec_dir, audio_out):
    """合成双声道 M4A：左声道麦克风，右声道系统声音。短的一路补静音，时间轴保持对齐。"""
    # 直接读取 AlignedWriter 固定格式的 PCM，绕过未正常关闭的 WAV 长度字段。
    tracks = []
    for filename in ("mic.wav", "system.wav"):
        path = os.path.join(rec_dir, filename)
        n = wav_samples(path) if os.path.isfile(path) and os.path.getsize(path) > 44 else 0
        tracks.append(np.memmap(path, mode="r", dtype="<i2", offset=44, shape=(n,)) if n else [])
    total = max(map(len, tracks))
    if total <= 0:
        raise UserValueError(t("两路均无录音"))
    with tempfile.TemporaryDirectory(dir=os.path.dirname(audio_out), prefix=".audio-") as folder:
        mixed = os.path.join(folder, "mixed.wav")
        with wave.open(mixed, "wb") as w:
            w.setparams((2, 2, SR, total, "NONE", "NONE"))
            for pos in range(0, total, 60 * SR):  # 每次一分钟，长会议也不占内存
                block = np.zeros((min(60 * SR, total - pos), 2), dtype="<i2")
                for channel, track in enumerate(tracks):
                    part = track[pos : pos + len(block)]
                    block[: len(part), channel] = part
                w.writeframes(block.tobytes())
        subprocess.run(
            [AFCONVERT, "-f", "m4af", "-d", "aac", "-b", "96000", mixed, audio_out],
            check=True,
            capture_output=True,
        )
    channels, seconds = audio_info(audio_out)
    if channels != 2 or abs(seconds - total / SR) > 0.15:
        raise RuntimeError(t("录音校验失败，已保留原始录音"))


def audio_info(path):
    """返回（声道数，秒数）。读不出来时报 ValueError。"""
    out = subprocess.run([AFINFO, path], check=True, capture_output=True).stdout.decode(errors="replace")
    channels = re.search(r"^Data format:\s+(\d+) ch,", out, re.M)
    seconds = re.search(r"^estimated duration: ([\d.]+) sec", out, re.M)
    if not channels or not seconds:
        raise UserValueError(t("读不出录音信息"))
    return int(channels[1]), float(seconds[1])


def safe_name(s):
    s = re.sub(r'[\\/:*?"<>|\n\r\t]+', " ", s).strip()
    return re.sub(r"\s+", " ", s)[:60]


def reserve_folder(base, meta, started, previous):
    """只重用本次配置的存档目录下的原文件夹，避免并发任务重名。"""
    if previous:
        folder = Path(previous)
        if (
            folder.is_absolute()
            and folder.is_dir()
            and not folder.is_symlink()
            and folder.resolve().parent == base.resolve()
        ):
            return folder
    name = safe_name(meta.get("name") or "") or "会议"
    stem = f"{name}_{started:%Y%m%d-%H%M}"
    index = 1
    while True:
        candidate = base / (stem if index == 1 else f"{stem}_{index}")
        try:
            candidate.mkdir(mode=0o700)
            return candidate
        except FileExistsError:
            index += 1


def publish(cfg, meta, paras, summary, directory, started, duration, status, *, partial):
    """全部输出通过校验后再替换存档。部分失败的重试不得覆盖之前的完整文件。"""
    base = output_dir(cfg)
    if base.resolve().is_relative_to(directory.resolve()):
        raise UserValueError(t("存档目录不能放在本场临时录音目录内"))
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    with workspace(base, "meeting") as stage:
        write_outputs(meta, paras, summary, directory, stage, duration, started, cfg.get("exports", ()))
        folder = reserve_folder(base, meta, started, status.folder)
        status.folder = str(folder)
        status.set("running", t("保存已校验的文件"))
        with records.editing(folder):
            replace_files(stage, folder, meta.get("redo") is True, partial)


def replace_files(stage, folder, again, partial):
    data = folder / records.DATA
    written = data.stat().st_mtime if data.is_file() else None
    if again and written is not None:
        shutil.copy2(data, folder / f"会议数据（{dt.datetime.now():%Y%m%d-%H%M%S} 重新识别前）.json")
    for item in sorted(Path(stage).iterdir(), key=lambda f: f.name == records.DATA):
        dest = folder / item.name
        if again and item.suffix == ".m4a" and dest.exists():
            continue  # 再压缩一次只会更差，留着原来那份
        if not partial or not dest.exists():
            keep_edited(dest, written)
            item.replace(dest)
    if not partial:
        copy_note(folder, records.load(folder))


def retire_recording(cfg, directory):
    """只移动应用管理的录音。命令行处理的外部目录原地保留。"""
    if directory.resolve().parent != (app_dir() / "录制中").resolve():
        return
    day = dt.date.today().strftime("%Y%m%d")
    root = data_path(cfg["trash_dir"]) / f"Hearlate_{day}"
    if root.resolve().is_relative_to(directory.resolve()):
        return
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    dest = root / directory.name
    if not os.path.lexists(dest):
        shutil.move(str(directory), str(dest))
