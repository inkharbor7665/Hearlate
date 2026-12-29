"""组织单场会议。每次运行独立加锁，出错时保留可恢复的录音。"""

import contextlib
import datetime as dt
import fcntl
import json
import os
import time
from pathlib import Path

from . import (
    apple,
    archive,
    cloud,
    config,
    fixes,
    i18n,
    notes,
    providers,
    quality,
    records,
    transcription,
    translation,
)
from .audio import SR, wav_samples
from .config import report as log
from .i18n import t
from .quality import fmt_time


def status_path(rec_dir):
    return config.app_dir() / "status" / (Path(rec_dir).name + ".json")


class Status:
    """供菜单栏轮询。状态在录音目录外，整理后仍可找到存档。"""

    def __init__(self, directory, listen=None):
        self.listen = listen
        self.path = status_path(directory)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.folder = None
        try:
            previous = json.loads(self.path.read_text(encoding="utf-8"))
            if isinstance(previous, dict) and isinstance(previous.get("folder"), str):
                self.folder = previous["folder"]
        except (OSError, ValueError):
            pass

    def set(self, state, message):
        obj = {"state": state, "message": message, "updated": time.strftime("%Y-%m-%d %H:%M:%S")}
        if self.folder:
            obj["folder"] = self.folder
        config.atomic_json(self.path, obj)
        log(f"[{state}] {message}")
        if self.listen:
            self.listen(state, message)


def main(rec_dir, listen=None):
    directory = Path(rec_dir).resolve(strict=True)
    with (directory / ".finalize.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            return 2
        return organize(directory, listen)


def read_meeting(directory):
    cfg = config.load_config()
    meta = json.loads((directory / "meta.json").read_text(encoding="utf-8"))
    # 只接收录制时的语言和本场词表。会议元数据不能指定服务地址、外部程序或目录。
    meta["language"] = cfg["language"] = meta.get("language") or cfg["language"]
    cfg["vocabulary"] = meta.get("vocabulary", cfg["vocabulary"])
    if meta.get("target_language") in providers.TARGETS:
        cfg["target_language"] = meta["target_language"]
    if isinstance(meta.get("summary_template"), str):
        cfg["summary_template"] = meta["summary_template"]
    meta["notes"] = notes.read(directory)
    meta["target_language"], meta["template"] = cfg["target_language"], cfg["summary_template"]
    started = dt.datetime.fromisoformat(meta["started"].replace("Z", "+00:00")).astimezone()
    meta["date_text"] = f"{started:%Y-%m-%d %H:%M}"
    return cfg, meta, started


def transcribe(cfg, meta, directory, status):
    state = transcription.RecognitionState(probe=meta.get("cloud_unavailable", False))
    system, mic = directory / "system.wav", directory / "mic.wav"
    duration = max(
        (wav_samples(p) / SR for p in (system, mic) if p.is_file() and p.stat().st_size >= 44), default=0
    )
    theirs = transcription.transcribe_channel(cfg, system, cfg["language"], "对方", status, state)
    # 线下会议：几个人围着一个麦克风，麦克风里不只是「我」
    room = meta.get("source") == "room"
    mine = transcription.transcribe_channel(
        {**cfg, "diarize": True} if room else cfg,
        mic,
        cfg["language"],
        "现场" if room else "我",
        status,
        state,
    )
    mine = quality.filter_speakers(mine, theirs, state.echo)
    paras = quality.paragraphs(theirs + mine)
    learned = fixes.read_session_fixes(directory) if cfg["ai_term_correction"] else {}
    fix = fixes.compile_table({**learned, **cfg["replacements"]})  # 用户自己填的优先
    for p in paras:
        p["text"] = fix(p["text"])
    # 导入的文件和纯线下的会议只有一路声音，不分你我
    alone = {"import": "对方"}.get(meta.get("source")) or ("现场" if room and not theirs else "")
    for p in paras if alone else ():
        p["speaker"] = p["speaker"].replace(alone, "发言人")
    speech = providers.speech(cfg)
    speech_name = i18n.provider_name(speech.name)
    engines = {
        "cloud": t("{0}（{1}）", speech_name, speech.model) if speech.model else speech_name,
        "whisper": t("本机 Whisper"),
        "system": t("Mac 自带识别"),
    }
    used = [key for key in engines if key in state.engines]
    asr_names = i18n.join_list([engines[key] for key in used]) or "—"
    # 「Mac 自带识别」这个名字里已经有「识别」了
    named = used and (used[-1] == "system" or (used == ["cloud"] and speech.api == "system"))
    asr = asr_names if named else t("{0} 识别", asr_names)
    meta["note"] = state.warning()
    if providers.free_route(cfg):
        translator = providers.TRANSLATORS[providers.free_translator(cfg)]["name"]
        meta["engine_note"] = t("{0}，{1}", asr, i18n.provider_name(translator))
    else:
        final, summary = providers.chat(cfg), providers.chat(cfg, "summary")
        meta["engine_note"] = t("{0}，{1} 翻译，{2} 生成纪要", asr, final.model, summary.model)
    log(f"{len(theirs)} + {len(mine)} segments -> {len(paras)} paragraphs, {duration:.0f}s")
    return paras, duration


class Translated:
    """已经翻好的句子，存在录音目录里。整理失败后重来时不重复翻译和计费。"""

    def __init__(self, cfg, directory):
        self.file, self.target = directory / "translated.json", cfg["target_language"]
        if engine := providers.free_translator(cfg):  # 机器翻的分开记，换一种或换路线后不混用
            self.target += "@" + engine
        try:
            data = json.loads(self.file.read_text(encoding="utf-8"))
            self.known = data["lines"] if data["target"] == self.target else {}
        except (OSError, ValueError, KeyError, TypeError):
            self.known = {}

    def save(self, known):
        try:
            config.atomic_json(self.file, {"target": self.target, "lines": known})
        except OSError as exc:
            log(f"translations not saved: {config.describe(exc)}")


def prepare_text(cfg, meta, paras, duration, status, transcript):
    problems, reason = [], ""
    done = Translated(cfg, transcript.parent)
    try:
        translation.translate_all(cfg, paras, status, done.known, done.save)
    except Exception as exc:
        log(f"translate failed: {config.describe(exc)}")
        problems.append("翻译")
        reason = str(exc) if isinstance(exc, apple.NotReady) else ""
    config.atomic_json(transcript, paras)

    summary = ""
    if providers.free_route(cfg):  # 免费路线不写纪要，没有纪要是正常的
        if count := sum(bool(p.get("untranslatable")) for p in paras):
            note = t("有 {0} 段的语言 Apple 翻译不支持，只保留原文", count)
            meta["note"] = "；".join(filter(None, [meta.get("note", ""), note]))
        return summary, problems, reason
    status.set("running", t("写会议纪要"))
    try:
        stamps = {fmt_time(p["start"]) for p in paras}
        summary = quality.validate_summary(translation.summarize(cfg, meta, paras, duration), stamps)
        if not summary.strip():
            raise ValueError(t("纪要为空"))
    except Exception as exc:
        log(f"summary failed: {config.describe(exc)}")
        problems.append("纪要")
    return summary, problems, reason


def _problem_text(problems):
    items = [item if i18n.is_zh() else t("译文" if item == "翻译" else item) for item in problems]
    return i18n.join_list(items)


def organize(directory, listen=None):
    status = Status(directory, listen)
    cfg, meta, started = read_meeting(directory)
    if (
        meta.get("local_audio")
        and cfg["final_asr"] not in providers.ON_DEVICE
        and os.getenv("MEETING_AUDIO_APPROVED") != cfg["final_asr"]
    ):
        status.set("failed", t("录音时选择了本机识别，请在应用里确认新的会后服务或切回本机"))
        return 1
    status.set("running", t("准备中"))
    cloud.USAGE.clear()
    paras, duration = transcribe(cfg, meta, directory, status)
    transcript = directory / "transcript.json"
    config.atomic_json(transcript, paras)
    if not paras:
        status.set("failed", t("整场都没认出说话声，可能没录到声音"))
        return 1
    if all(p.get("unclear") for p in paras):
        status.set("failed", t("整场都没听清，录音已保留，联网后可以重新整理"))
        return 1

    summary, problems, reason = prepare_text(cfg, meta, paras, duration, status, transcript)
    if providers.free_route(cfg) and status.folder:
        # 以前用别的路线整理过、已经有纪要的，重新整理时留着
        with contextlib.suppress(OSError, ValueError, KeyError):
            summary = records.load(status.folder)["summary"]
    if problems and meta.get("redo"):  # 原来那份是完整的，不拿半成品去换
        status.set("failed", t("{0}未完成", _problem_text(problems)))
        return 1
    if summary and not meta.get("name") and cfg["auto_title"]:
        meta["name"] = translation.title(cfg, summary)
    status.set("running", t("保存会议记录"))
    if problems:
        meta["note"] = "；".join(filter(None, ["待补：" + "、".join(problems), meta["note"]]))
    meta["usage"] = cloud.USAGE.report()
    archive.publish(
        cfg, meta, paras, summary, directory, started, duration, status, partial=bool(problems)
    )
    if problems:
        message = t("{0}未完成，全文和录音已存好，可重新整理", _problem_text(problems))
        status.set("failed", t("{0}。{1}", reason, message) if reason else message)
        return 1

    status.set("done", t("整理完成"))
    if not cfg["keep_raw"] and os.getenv("MEETING_KEEP_RAW") != "1":
        try:
            archive.retire_recording(cfg, directory)
        except OSError as exc:
            log(f"raw recording retained: {config.describe(exc)}")
    return 0
