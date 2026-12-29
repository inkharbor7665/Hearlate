"""整理好之后的操作：导入录音、改名、换译文、重写纪要、提问、检查服务。界面和命令行共用。"""

import contextlib
import datetime as dt
import json
import shutil
import subprocess
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

from . import (
    apple,
    archive,
    cloud,
    config,
    exports,
    files,
    fixes,
    i18n,
    machine,
    notes,
    pipeline,
    providers,
    quality,
    records,
    speech,
    system,
    todos,
    translation,
)
from .audio import AFCONVERT, SR
from .config import UserError
from .i18n import t

AVCONVERT = "/usr/bin/avconvert"


def explain(exc, name):
    """把服务报的错说成人话。"""
    name = i18n.provider_name(name)
    status = getattr(exc, "status", None)
    if isinstance(exc, cloud.MissingKeyError):
        return UserError(t("还没填 {0} 的密钥", name))
    if status in (401, 403):
        return UserError(t("{0} 不认这个密钥，请检查有没有填错、有没有权限", name))
    if status == 402:
        return UserError(t("{0} 账户余额不足", name))
    if status == 404:
        return UserError(t("{0} 找不到这个模型或地址，请检查模型名称和服务地址", name))
    if status == 429:
        return UserError(t("{0} 请求太频繁或额度用完，请稍后再试", name))
    if status:
        return UserError(t("{0} 返回错误（HTTP {1}）", name, status))
    if isinstance(exc, cloud.PermanentError):
        return UserError(str(exc))
    if isinstance(exc, OSError):
        return UserError(t("连不上 {0}，请检查网络和服务地址", name))
    return UserError(t("{0} 返回的内容不完整，请重试或换一个模型", name))


def endpoint_for(kind, provider, base_url="", model=""):
    """检查设置窗口里还没保存的选择，不读用户配置里的地址和模型。"""
    known = providers.CHAT if kind == "chat" else providers.SPEECH
    if provider not in known:
        raise UserError(t("没有这个服务商"))
    if base_url:
        providers.check_url(base_url)
    if kind == "chat":
        cfg = {"chat_provider": provider, "chat_base_url": base_url, "final_model": model}
        return providers.chat(cfg), cfg
    cfg = {"final_asr": provider, "live_asr": provider, "stt_base_url": base_url, "stt_model": model}
    return providers.speech(cfg), {**cfg, "vocabulary": "", "diarize": False}


def models(kind, provider, base_url=""):
    endpoint, _ = endpoint_for(kind, provider, base_url)
    if kind == "speech" and endpoint.api != "openai":
        return [endpoint.model] if endpoint.model else []  # 这几家没有统一的模型列表接口
    if not endpoint.base_url:
        raise UserError(t("请先填服务地址"))
    try:
        return cloud.list_models(endpoint)
    except (cloud.ServiceError, OSError, ValueError, KeyError, TypeError) as exc:
        raise explain(exc, endpoint.name) from exc


def check_standard(key, provider="xai"):
    """Only synthetic inputs, official presets and the supplied candidate. Never use fallback."""
    if provider not in providers.standard_providers():
        raise UserError(t("没有这个服务商"))
    if not key or len(key) > 2048 or not all(33 <= ord(c) <= 126 for c in key):
        raise UserError(t("请先粘贴密钥"))
    cfg = {"live_asr": provider, "final_asr": provider, "chat_provider": provider}
    name = i18n.provider_name(providers.CHAT[provider]["name"])
    target = providers.target_english(config.load_config())
    source = "Nos vemos el viernes." if target == "English" else "See you on Friday."
    stage = t("语音识别")
    try:
        speech.transcribe(cfg, np.zeros(SR, dtype=np.float32), "en", timeout=15, key=key)
        for role, prompt in (
            ("live", f"Translate into {target}. Return only the translation: {source}"),
            ("summary", "Summarize in one sentence: We agreed to meet on Friday."),
        ):
            stage = t("翻译") if role == "live" else t("纪要")
            reply = cloud.ask(
                providers.chat(cfg, role),
                [{"role": "user", "content": prompt}],
                timeout=15,
                retries=1,
                json_mode=False,
                thinking=role == "summary",
                max_tokens=512,
                key=key,
            )
            if role == "live":
                sample = f"{source} → {reply[:120]}"
    except Exception as exc:
        raise explain(exc, f"{name} · {stage}") from exc
    return {"ok": True, "sample": sample}


def check(kind, provider, base_url="", model="", *, key=None):
    """真的发一次最小的请求：翻译一个词，或识别一秒静音。会产生极少量费用。

    kind 是 translator 时测免费路线的翻译。
    """
    if kind == "translator":
        return _check_translator(provider)
    endpoint, cfg = endpoint_for(kind, provider, base_url, model)
    started = time.monotonic()
    try:
        if kind == "chat":
            message = [{"role": "user", "content": "Translate to Chinese, reply with one word: hello"}]
            cloud.ask(
                endpoint,
                message,
                timeout=30,
                retries=1,
                json_mode=False,
                thinking=False,
                max_tokens=512,
                key=key,
            )
        elif endpoint.api == "local":
            raise UserError(t("本机识别不需要检查连接"))
        elif endpoint.api == "system" and system.tool() is None:
            raise UserError(t("Mac 自带识别要 macOS 26 或更新的系统"))
        elif endpoint.api == "system":
            return {"message": t("可以用。每种语言第一次用之前要下载语音包"), "ms": 0}
        else:
            speech.transcribe(cfg, np.zeros(SR, dtype=np.float32), "en", timeout=30, key=key)
    except UserError:
        raise
    except Exception as exc:
        # 静音没有字，有的服务会回一个残缺的结果。连得上、密钥也对，就算通过
        if kind != "speech" or isinstance(exc, (cloud.ServiceError, OSError)):
            raise explain(exc, endpoint.name) from exc
    return {
        "message": t("{0} 可以用（{1}）", i18n.provider_name(endpoint.name), endpoint.model),
        "ms": round((time.monotonic() - started) * 1000),
    }


# ---------------------------------------------------------------- 已有存档


def _settings(meeting):
    cfg = config.load_config()
    cfg["language"], cfg["target_language"] = meeting["language"], meeting["target_language"]
    return cfg


def show(folder):
    folder = records.locate(folder)
    meeting = records.load(folder)
    detail = {k: meeting[k] for k in ("engine_note", "template", "speakers")}
    detail["usage"] = meeting.get("usage", {})
    detail["gap_marks"] = records.gap_marks(meeting)
    detail["summary"] = i18n.summary_display(records.shown(meeting)["summary"])
    detail["todos"] = todos.of(meeting)
    detail["notes"] = notes.shown(meeting)
    detail["talk"] = records.talk(meeting)
    detail["chapters"] = records.shown(meeting).get("chapters", [])
    detail["source"] = meeting.get("source", "")
    detail["paragraphs"] = [
        {
            "start": p["start"],
            "end": p["end"],
            "speaker": p["speaker"],
            "text": p["text"],
            "zh": p.get("zh", ""),
            "unclear": bool(p.get("unclear")),
            "warnings": i18n.warnings_text(
                quality.warnings(p, meeting.get("language", ""), meeting.get("target_language", ""))
            ),
        }
        for p in meeting["paragraphs"]
    ]
    return {**records.brief(folder, meeting), **detail}


def export(folder, kind, mode="both", out=""):
    folder = records.locate(folder)
    content = exports.render(records.shown(records.load(folder)), kind, mode)
    path = Path(out).expanduser().absolute() if out else files.path(folder, exports.FORMATS[kind])
    path.write_text(content, encoding="utf-8", newline="")
    return path


def rename(folder, speakers=None, name=None):
    """只改显示的名字，原始的「对方 1」保留在数据里，随时能改回来。"""
    folder = records.locate(folder)
    if speakers is not None and (
        not isinstance(speakers, dict) or not all(isinstance(v, str) for v in speakers.values())
    ):
        raise UserError(t("发言人名字格式不对"))
    with records.editing(folder):
        meeting = records.load(folder)
        if speakers is not None:
            known = {p["speaker"] for p in meeting["paragraphs"]}
            merged = {
                **meeting["speakers"],
                **{k: v.strip()[:40] for k, v in speakers.items() if k in known},
            }
            meeting["speakers"] = {k: v for k, v in merged.items() if v and v != k}
        if name is not None:
            meeting["name"] = name.strip()[:100]
        archive.rewrite(folder, meeting, config.load_config()["exports"])
    return folder


def correct(folder, wrong, right, remember=False):
    """把认错的词在这场会议里全部改掉。remember 表示以后的会议也这么改。返回改了几段。"""
    folder = records.locate(folder)
    if not wrong.strip():
        raise UserError(t("请填要改的词"))
    fix = fixes.compile_table({wrong: right})
    count = 0
    with records.editing(folder):
        meeting = records.load(folder)
        for p in meeting["paragraphs"]:
            old = (p["text"], p.get("zh", ""))
            p["text"] = fix(p["text"])
            if "zh" in p:
                p["zh"] = fix(p["zh"])
            count += old != (p["text"], p.get("zh", ""))
        summary = fix(meeting["summary"])
        for c in meeting.get("chapters", []):
            c["title"] = fix(c["title"])
        if count or summary != meeting["summary"]:
            meeting["summary"] = summary
            archive.rewrite(folder, meeting, config.load_config()["exports"])
    if remember:
        table = {**config.load_config()["replacements"], wrong.strip(): right.strip()}
        config.save_setting("replacements", table)
    return count


def _check_translator(provider):
    if provider not in providers.TRANSLATORS:
        raise UserError(t("没有这个服务商"))
    cfg = config.load_config()
    cfg.update(service_route="free", free_translator=provider, language="en", target_language="es")
    name = providers.TRANSLATORS[provider]["name"]
    started = time.monotonic()
    try:
        if not (result := machine.translate(cfg, ["Hello."])[0]).get("text"):
            raise UserError(t("{0}没翻成：{1}", i18n.provider_name(name), result.get("error", "")))
    except UserError:
        raise
    except Exception as exc:
        raise explain(exc, name) from exc
    return {
        "message": t("{0} 可以用", i18n.provider_name(name)),
        "ms": round((time.monotonic() - started) * 1000),
    }


def redo(folder, language="", listen=None):
    """用存档里的录音重新识别、翻译和写纪要，比如换了识别服务，或者当时选错了语言。

    原来的会议数据另存一份，录音不动。录音是压缩过的，效果会比第一次用原始录音略差。
    没有全部做完时不动原来的记录，可以像普通录音一样重试。
    """
    folder = records.locate(folder)
    meeting = records.load(folder)
    if language and language != "auto" and language not in providers.LANGUAGE_NAMES:
        raise UserError(t("会议语言无效"))
    audio = files.find(folder, files.AUDIO)
    if audio is None:
        raise UserError(t("这场会议没有留下录音"))
    cfg = config.load_config()
    if meeting["summary"] and providers.free_route(cfg):
        raise UserError(
            t("免费路线不写纪要，重新识别会丢掉已有的纪要。请先在设置里换成「自带 API」路线")
        )
    source = meeting.get("source", "")
    if "source" not in meeting and any(p["speaker"].startswith("发言人") for p in meeting["paragraphs"]):
        source = "import"  # 以前的存档没记来源，那时只有导入的文件叫「发言人」
    imported = source == "import"
    with config.workspace(config.app_dir(), "redo") as stage:
        if listen:
            listen("running", t("读取录音"))
        raw, ready = Path(stage, "raw.wav"), Path(stage, "meeting")
        ready.mkdir(mode=0o700)
        command = [AFCONVERT, "-f", "WAVE", "-d", f"LEI16@{SR}", str(audio), str(raw)]
        try:
            subprocess.run(command, check=True, capture_output=True, timeout=3600)
        except (OSError, subprocess.SubprocessError) as exc:
            raise UserError(t("录音打不开，可能已经损坏")) from exc
        # 左声道是麦克风，右声道是电脑里的声音，见 archive.export_audio
        _split_stereo(raw, None if imported else ready / "mic.wav", ready / "system.wav")
        meta = {
            "name": meeting["name"],
            "started": meeting["started"]
            or dt.datetime.now().astimezone().isoformat(timespec="seconds"),
            "language": language or meeting["language"],
            "target_language": meeting["target_language"],
            "summary_template": meeting["template"],
            "vocabulary": cfg["vocabulary"],
            "redo": True,
            "recording_gaps": meeting.get("recording_gaps", {}),
            # 重新识别后「对方 1」不一定还是同一个人，只有不编号的名字能沿用
            "speakers": {
                k: v for k, v in meeting["speakers"].items() if k in ("我", "对方", "现场", "发言人")
            },
            "source": source,
            "original": meeting.get("original", ""),
        }
        (ready / "meta.json").write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
        notes.write(ready, meeting.get("notes", []))
        directory = _place(ready, "重新识别", folder)
    code, status = _organize(directory, listen)
    if code != 0:
        raise UserError(t("{0}。原来的记录没有改动", status["message"]))
    return folder


def _organize(directory, listen):
    try:
        code = pipeline.main(str(directory), listen)
    except Exception as exc:  # 不能让状态一直停在「整理中」
        reason = str(exc) if isinstance(exc, UserError) else t("整理程序出错（{0}）", type(exc).__name__)
        pipeline.Status(directory).set("failed", reason)
        raise
    return code, json.loads(pipeline.status_path(directory).read_text(encoding="utf-8"))


def _split_stereo(source, left, right):
    with wave.open(str(source), "rb") as r:
        if (r.getnchannels(), r.getsampwidth(), r.getframerate()) != (2, 2, SR):
            raise UserError(t("录音格式不对，不能重新识别"))
        with contextlib.ExitStack() as files:
            out = []
            for path in (left, right):
                w = files.enter_context(wave.open(str(path), "wb")) if path else None
                if w:
                    w.setparams((1, 2, SR, 0, "NONE", "NONE"))
                out.append(w)
            while block := r.readframes(60 * SR):
                both = np.frombuffer(block, dtype="<i2").reshape(-1, 2)
                for channel, w in enumerate(out):
                    if w:
                        w.writeframes(both[:, channel].tobytes())


def _place(ready, label, folder=None):
    """放进录音目录，撞名时加编号。folder 是要更新的存档，新会议不填。"""
    base = config.app_dir() / "录制中"
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    stem = f"{dt.datetime.now():%Y%m%d-%H%M%S}-{label}"
    index, directory = 1, base / stem
    while directory.exists():
        index += 1
        directory = base / f"{stem}{index}"
    if folder:  # 要先写。放好录音才写的话，正好断在中间，再整理时会多出一场一样的会议
        status = pipeline.Status(directory)
        status.folder = str(folder)
        status.set("running", t("准备中"))
    ready.rename(directory)
    return directory


def _settled(note, done):
    """补好了一样，从「待补：翻译、纪要；其他说明」里去掉它。"""
    head, _, rest = note.partition("；")
    if not head.startswith("待补："):
        return note
    left = [x for x in head.removeprefix("待补：").split("、") if x != done]
    return "；".join(filter(None, ["待补：" + "、".join(left) if left else "", rest]))


def summarize(folder, template="", instructions=""):
    folder = records.locate(folder)
    meeting = records.load(folder)
    cfg = _settings(meeting)
    cfg["summary_template"] = template or meeting["template"]
    if instructions:
        cfg["summary_instructions"] = instructions
    endpoint = providers.chat(cfg, "summary")
    try:
        text = translation.summarize(cfg, meeting, meeting["paragraphs"], meeting["duration"])
    except Exception as exc:
        raise explain(exc, endpoint.name) from exc
    with records.editing(folder):
        meeting = records.load(folder)  # 写纪要要几十秒，这期间可能改过名字
        meeting["summary"] = quality.validate_summary(text, records.stamps(meeting))
        meeting["template"] = cfg["summary_template"]
        meeting["note"] = _settled(meeting["note"], "纪要")
        archive.rewrite(folder, meeting, cfg["exports"])
    return i18n.summary_display(records.shown(meeting)["summary"])


def clipboard_text(folder, template=""):
    """复制给用户自己的 AI 写纪要用的文字。只读，不联网。"""
    meeting = records.shown(records.load(records.locate(folder)))
    cfg = _settings(meeting)
    cfg["summary_template"] = template or meeting["template"]
    return translation.clipboard_text(cfg, meeting, meeting["paragraphs"], meeting["duration"])


def translate(folder, target, listen=None):
    folder = records.locate(folder)
    meeting = records.load(folder)
    if target not in providers.TARGETS:
        raise UserError(t("不支持这种译文语言"))
    same = target == meeting["target_language"]
    meeting["target_language"] = target
    cfg = _settings(meeting)
    paras = [dict(p) for p in meeting["paragraphs"]]
    for p in paras:  # 同一种语言只补没翻成的，换语言就全部重翻
        if not same or p.get("translation_failed"):
            p.pop("zh", None)
            p.pop("mt", None)
            p.pop("translation_failed", None)
    known = {translation.line_key(p): p["zh"] for p in paras if p.get("zh")}

    class Progress:
        @staticmethod
        def set(state, message):
            if listen:
                listen(state, message)

    try:
        translation.translate_all(cfg, paras, Progress, known)
    except apple.NotReady:
        raise  # 说清楚缺什么，比「稍后再试」有用
    except Exception as exc:
        # 半途而废的译文不写进存档，原来的保持不动
        raise UserError(t("有几句没翻成，存档没有改动，请稍后再试")) from exc
    with records.editing(folder):
        now = records.load(folder)
        if now["paragraphs"] != meeting["paragraphs"]:
            raise UserError(t("翻译的时候这场会议的文字改过了，请再翻一次"))
        now["paragraphs"], now["target_language"] = paras, target
        now["note"] = _settled(now["note"], "翻译")
        archive.rewrite(folder, now, cfg["exports"])
    return folder


def ask(folder, question):
    folder = records.locate(folder)
    meeting = records.shown(records.load(folder))
    if not question.strip():
        raise UserError(t("请输入问题"))
    cfg = _settings(meeting)
    try:
        return translation.answer(cfg, meeting, meeting["paragraphs"], question.strip())
    except Exception as exc:
        raise explain(exc, providers.chat(cfg, "summary").name) from exc


# ---------------------------------------------------------------- 导入音视频文件


def _to_wav(source, target):
    """转成 16kHz 单声道 WAV。系统自带工具读不了的格式，装了 FFmpeg 就用它。"""
    convert = [AFCONVERT, "-f", "WAVE", "-d", f"LEI16@{SR}", "-c", "1"]
    with tempfile.TemporaryDirectory(prefix="hearlate-") as folder:
        audio = Path(folder, "audio.m4a")
        plans = [
            [[*convert, str(source), str(target)]],
            [
                [AVCONVERT, "-p", "PresetAppleM4A", "-s", str(source), "-o", str(audio)],
                [*convert, str(audio), str(target)],
            ],
        ]
        if tool := shutil.which("ffmpeg") or next(
            (p for p in ("/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg") if Path(p).exists()), None
        ):
            base = [tool, "-nostdin", "-v", "error", "-y", "-protocol_whitelist", "file", "-i"]
            plans.append([[*base, f"file:{source}", "-vn", "-ac", "1", "-ar", str(SR), str(target)]])
        for plan in plans:
            try:
                for command in plan:
                    subprocess.run(command, check=True, capture_output=True, timeout=3600)
                return
            except (OSError, subprocess.SubprocessError):
                Path(target).unlink(missing_ok=True)
    raise UserError(t("读不了这个文件。支持常见的音频和 MP4、MOV 视频，MKV、WebM 需要先装 FFmpeg"))


def _plain_header(source, target):
    """afconvert 写的 WAV 头比录音程序写的长，换成统一的 44 字节头。"""
    with wave.open(str(source), "rb") as r, wave.open(str(target), "wb") as w:
        if (r.getnchannels(), r.getsampwidth(), r.getframerate()) != (1, 2, SR):
            raise UserError(t("转换后的音频格式不对"))
        if not r.getnframes():
            raise UserError(t("文件里没有声音"))
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        while block := r.readframes(60 * SR):
            w.writeframes(block)


def import_file(source, name="", language="", listen=None):
    """把已有的录音或视频当成一场会议整理。只读原文件，不会移动或修改它。"""
    source = Path(source).expanduser().absolute()
    if not source.is_file():
        raise UserError(t("找不到这个文件"))
    if language and language != "auto" and language not in providers.LANGUAGE_NAMES:
        raise UserError(t("会议语言无效"))
    cfg = config.load_config()
    started = dt.datetime.fromtimestamp(source.stat().st_mtime).astimezone()
    config.app_dir().mkdir(mode=0o700, parents=True, exist_ok=True)
    # 先在旁边转换，成功后才放进录音目录，免得留下打不开的半成品
    with config.workspace(config.app_dir(), "import") as stage:
        if listen:
            listen("running", t("读取文件"))
        _to_wav(source, Path(stage, "raw.wav"))
        ready = Path(stage, "meeting")
        ready.mkdir(mode=0o700)
        _plain_header(Path(stage, "raw.wav"), ready / "system.wav")
        meta = {
            "name": name.strip()[:100] or source.stem[:100],
            "started": started.isoformat(timespec="seconds"),
            "language": language or cfg["language"],
            "vocabulary": cfg["vocabulary"],
            "source": "import",
            "original": source.name,  # 会议名会改，靠它认出导入过
        }
        (ready / "meta.json").write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
        directory = _place(ready, "导入")
    code, status = _organize(directory, listen)
    if code != 0 and not status.get("folder"):
        raise UserError(status["message"])
    return status["folder"], status["message"] if code else ""


MEDIA = {
    ".m4a",
    ".mp3",
    ".wav",
    ".aac",
    ".aiff",
    ".aif",
    ".caf",
    ".flac",
    ".ogg",
    ".opus",
    ".mp4",
    ".mov",
}
MEDIA |= {".m4v", ".mkv", ".webm"}


def import_many(paths, language="", listen=None):
    """一次整理多个录音，也可以给文件夹（只看第一层）。一个失败不影响别的，以前导入过的跳过。"""
    files = []
    for path in (Path(p).expanduser().absolute() for p in paths):
        if path.is_dir():
            inside = (
                f for f in path.iterdir() if f.suffix.lower() in MEDIA and not f.name.startswith(".")
            )
            files += sorted(f for f in inside if f.is_file())
        else:
            files.append(path)
    if not files:
        raise UserError(t("这里面没有录音或视频"))
    done = {(m["original"], records.when(m["started"])) for _, m in records.every() if m.get("original")}
    results, files = [], list(dict.fromkeys(files))
    for number, file in enumerate(files, 1):
        prefix = t("第 {0} 个，共 {1} 个：", number, len(files))

        def tell(state, message, at=prefix):
            if listen:
                listen(state, at + message)

        entry = {"file": str(file), "folder": "", "note": "", "error": ""}
        results.append(entry)
        try:
            if file.is_file():
                if (file.name, float(int(file.stat().st_mtime))) in done:
                    entry["note"] = t("以前导入过，跳过了")
                    continue
            entry["folder"], entry["note"] = import_file(file, "", language, tell)
        except UserError as exc:
            entry["error"] = str(exc)
        except Exception as exc:
            config.log("app", f"import failed: {config.describe(exc)}")
            entry["error"] = t("没有整理成（{0}）", type(exc).__name__)
    return results


# ---------------------------------------------------------------- 占用空间


def storage():
    """各场会议的录音占多少空间，大的在前。"""
    found = []
    for folder, meeting in records.every():
        if audio := files.find(folder, files.AUDIO):
            found.append({**records.brief(folder, meeting), "bytes": audio.stat().st_size})
    return {
        "bytes": sum(x["bytes"] for x in found),
        "meetings": sorted(found, key=lambda x: -x["bytes"]),
    }


def drop_audio(folders=(), days=0):
    """把录音移到废纸篓，文字、译文和纪要都留着。days 表示只动这么多天以前的会议。

    清空废纸篓之前都能放回来。放回来要用原来的文件名。
    """
    if bool(folders) == bool(days):
        raise UserError(t("请选要清理的会议，或者写明清理多少天以前的"))
    if days:
        before = records.days_ago(days)  # 没有时间的不算旧的，不动
        chosen = [folder for folder, m in records.every() if 0 < records.when(m["started"]) < before]
    else:
        chosen = [records.locate(folder) for folder in folders]
    cfg = config.load_config()
    root = config.data_path(cfg["trash_dir"]) / f"Hearlate_{dt.date.today():%Y%m%d}"
    freed, moved = 0, []
    for folder in chosen:
        with records.editing(folder):
            audio = files.find(folder, files.AUDIO)
            if audio is None or audio.is_symlink():
                continue
            root.mkdir(mode=0o700, parents=True, exist_ok=True)
            dest, n = root / f"{folder.name} {audio.name}", 1
            while dest.exists():  # 不盖掉废纸篓里已有的
                n += 1
                dest = root / f"{folder.name} {n} {audio.name}"
            size = audio.stat().st_size
            shutil.move(str(audio), str(dest))
        freed += size
        moved.append(str(folder))
    return {"bytes": freed, "folders": moved, "trash": str(root) if moved else ""}
