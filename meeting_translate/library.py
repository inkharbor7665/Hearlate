"""整理好之后的操作：导入录音、改名、换译文、重写纪要、提问、检查服务。界面和命令行共用。"""

import datetime as dt
import json
import shutil
import subprocess
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

from . import archive, cloud, config, exports, pipeline, providers, quality, records, speech, translation
from .audio import AFCONVERT, SR
from .config import UserError

AVCONVERT = "/usr/bin/avconvert"


def explain(exc, name):
    """把服务报的错说成人话。"""
    status = getattr(exc, "status", None)
    if isinstance(exc, cloud.MissingKeyError):
        return UserError(f"还没填 {name} 的密钥")
    if status in (401, 403):
        return UserError(f"{name} 不认这个密钥，请检查有没有填错、有没有权限")
    if status == 402:
        return UserError(f"{name} 账户余额不足")
    if status == 404:
        return UserError(f"{name} 找不到这个模型或地址，请检查模型名称和服务地址")
    if status == 429:
        return UserError(f"{name} 请求太频繁或额度用完，请稍后再试")
    if status:
        return UserError(f"{name} 返回错误（HTTP {status}）")
    if isinstance(exc, cloud.PermanentError):
        return UserError(str(exc))
    if isinstance(exc, OSError):
        return UserError(f"连不上 {name}，请检查网络和服务地址")
    return UserError(f"{name} 返回的内容不完整，请重试或换一个模型")


def endpoint_for(kind, provider, base_url="", model=""):
    """检查设置窗口里还没保存的选择，不读用户配置里的地址和模型。"""
    known = providers.CHAT if kind == "chat" else providers.SPEECH
    if provider not in known:
        raise UserError("没有这个服务商")
    if base_url:
        providers.check_url(base_url)
    if kind == "chat":
        cfg = {"chat_provider": provider, "chat_base_url": base_url, "final_model": model}
        return providers.chat(cfg), cfg
    cfg = {"final_asr": provider, "live_asr": provider, "stt_base_url": base_url, "stt_model": model}
    return providers.speech(cfg), {**cfg, "vocabulary": "", "diarize": False}


def models(kind, provider, base_url=""):
    endpoint, _ = endpoint_for(kind, provider, base_url)
    if endpoint.api in ("deepgram", "elevenlabs", "xai", "local"):
        return [endpoint.model] if endpoint.model else []  # 这几家没有统一的模型列表接口
    if not endpoint.base_url:
        raise UserError("请先填服务地址")
    try:
        return cloud.list_models(endpoint)
    except (cloud.ServiceError, OSError, ValueError, KeyError, TypeError) as exc:
        raise explain(exc, endpoint.name) from exc


def check(kind, provider, base_url="", model=""):
    """真的发一次最小的请求：翻译一个词，或识别一秒静音。会产生极少量费用。"""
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
            )
        elif endpoint.api == "local":
            raise UserError("本机识别不需要检查连接")
        else:
            speech.transcribe(cfg, np.zeros(SR, dtype=np.float32), "en", timeout=30)
    except UserError:
        raise
    except Exception as exc:
        # 静音没有字，有的服务会回一个残缺的结果。连得上、密钥也对，就算通过
        if kind != "speech" or isinstance(exc, (cloud.ServiceError, OSError)):
            raise explain(exc, endpoint.name) from exc
    return {
        "message": f"{endpoint.name} 可以用（{endpoint.model}）",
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
    detail["summary"] = records.shown(meeting)["summary"]
    detail["paragraphs"] = [
        {
            "start": p["start"],
            "end": p["end"],
            "speaker": p["speaker"],
            "text": p["text"],
            "zh": p.get("zh", ""),
            "unclear": bool(p.get("unclear")),
            "warnings": quality.warnings(p),
        }
        for p in meeting["paragraphs"]
    ]
    return {**records.brief(folder, meeting), **detail}


def export(folder, kind, mode="both", out=""):
    folder = records.locate(folder)
    content = exports.render(records.shown(records.load(folder)), kind, mode)
    path = Path(out).expanduser().absolute() if out else folder / exports.FORMATS[kind]
    path.write_text(content, encoding="utf-8", newline="")
    return path


def rename(folder, speakers=None, name=None):
    """只改显示的名字，原始的「对方 1」保留在数据里，随时能改回来。"""
    folder = records.locate(folder)
    meeting = records.load(folder)
    if speakers is not None:
        known = {p["speaker"] for p in meeting["paragraphs"]}
        if not isinstance(speakers, dict) or not all(isinstance(v, str) for v in speakers.values()):
            raise UserError("发言人名字格式不对")
        merged = {
            **meeting["speakers"],
            **{k: v.strip()[:40] for k, v in speakers.items() if k in known},
        }
        meeting["speakers"] = {k: v for k, v in merged.items() if v and v != k}
    if name is not None:
        meeting["name"] = name.strip()[:100]
    archive.rewrite(folder, meeting, config.load_config()["exports"])
    return folder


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
    meeting["summary"] = quality.validate_summary(text, records.stamps(meeting))
    meeting["template"] = cfg["summary_template"]
    meeting["note"] = "" if meeting["note"] == "待补：纪要" else meeting["note"]
    archive.rewrite(folder, meeting, cfg["exports"])
    return records.shown(meeting)["summary"]


def translate(folder, target, listen=None):
    folder = records.locate(folder)
    meeting = records.load(folder)
    if target not in providers.TARGETS:
        raise UserError("不支持这种译文语言")
    same = target == meeting["target_language"]
    meeting["target_language"] = target
    cfg = _settings(meeting)
    paras = [dict(p) for p in meeting["paragraphs"]]
    for p in paras:  # 同一种语言只补没翻成的，换语言就全部重翻
        if not same or p.get("translation_failed"):
            p.pop("zh", None)
            p.pop("translation_failed", None)
    known = {translation.line_key(p): p["zh"] for p in paras if p.get("zh")}

    class Progress:
        @staticmethod
        def set(state, message):
            if listen:
                listen(state, message)

    try:
        translation.translate_all(cfg, paras, Progress, known)
    except Exception as exc:
        # 半途而废的译文不写进存档，原来的保持不动
        raise UserError("有几句没翻成，存档没有改动，请稍后再试") from exc
    meeting["paragraphs"] = paras
    meeting["note"] = "" if meeting["note"] == "待补：翻译" else meeting["note"]
    archive.rewrite(folder, meeting, cfg["exports"])
    return folder


def ask(folder, question):
    folder = records.locate(folder)
    meeting = records.shown(records.load(folder))
    if not question.strip():
        raise UserError("请输入问题")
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
    raise UserError("读不了这个文件。支持常见的音频和 MP4、MOV 视频，MKV、WebM 需要先装 FFmpeg")


def _plain_header(source, target):
    """afconvert 写的 WAV 头比录音程序写的长，换成统一的 44 字节头。"""
    with wave.open(str(source), "rb") as r, wave.open(str(target), "wb") as w:
        if (r.getnchannels(), r.getsampwidth(), r.getframerate()) != (1, 2, SR):
            raise UserError("转换后的音频格式不对")
        if not r.getnframes():
            raise UserError("文件里没有声音")
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        while block := r.readframes(60 * SR):
            w.writeframes(block)


def import_file(source, name="", language="", listen=None):
    """把已有的录音或视频当成一场会议整理。只读原文件，不会移动或修改它。"""
    source = Path(source).expanduser().absolute()
    if not source.is_file():
        raise UserError("找不到这个文件")
    if language and language != "auto" and language not in providers.LANGUAGE_NAMES:
        raise UserError("会议语言无效")
    cfg = config.load_config()
    started = dt.datetime.fromtimestamp(source.stat().st_mtime).astimezone()
    base = config.app_dir() / "录制中"
    base.mkdir(mode=0o700, parents=True, exist_ok=True)
    # 先在旁边转换，成功后才放进录音目录，免得留下打不开的半成品
    with tempfile.TemporaryDirectory(dir=config.app_dir(), prefix=".import-") as stage:
        if listen:
            listen("running", "读取文件")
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
        }
        (ready / "meta.json").write_text(json.dumps(meta, ensure_ascii=False), encoding="utf-8")
        directory = base / f"{dt.datetime.now():%Y%m%d-%H%M%S}-导入"
        index = 1
        while directory.exists():
            index += 1
            directory = base / f"{dt.datetime.now():%Y%m%d-%H%M%S}-导入{index}"
        ready.rename(directory)
    code = pipeline.main(str(directory), listen)
    status = json.loads(pipeline.status_path(directory).read_text(encoding="utf-8"))
    if code != 0 and not status.get("folder"):
        raise UserError(status["message"])
    return status["folder"], status["message"] if code else ""
