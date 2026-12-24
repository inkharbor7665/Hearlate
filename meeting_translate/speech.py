"""各家语音识别的适配层。

不管哪一家，transcribe 都返回 [{'text', 'start', 'end'}]（秒，相对这段音频开头），区分发言人时多一个 'who'。
云端明确说没有字时返回空列表；返回内容残缺时报 ValueError，那里面可能有真说过的话。
"""

import base64
import io
import json
import math
import re
import subprocess
import tempfile
import time
import wave
from pathlib import Path
from urllib.parse import urlencode

import numpy as np

from . import cloud, providers, system
from .audio import AFCONVERT, SR
from .config import describe, log


def keyterms(cfg):
    terms = [t.strip() for t in cfg.get("vocabulary", "").split(",")]
    return [t[:50] for t in terms if t][:100]


def has_timing(cfg):
    """这一家给不给时间。不给的话，要按停顿切成短段送出去，用段落的位置当时间。"""
    return providers.speech(cfg).options.get("timing") != "none"


def can_diarize(cfg):
    return bool(cfg.get("diarize") and providers.speech(cfg).options.get("diarize"))


# ---------------------------------------------------------------- 打包音频


def to_wav(audio):
    pcm = (np.clip(audio, -1, 1) * 32767).astype("<i2").tobytes()
    buf = io.BytesIO()
    with wave.open(buf, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(pcm)
    return buf.getvalue()


def compress_audio(wav):
    """把 WAV 压成 AAC（每 5 分钟不到 2 MB，WAV 要 9.6 MB）。压不成返回 None，调用方改发 WAV。

    上传慢的时候，发 WAV 会超时，所以先压再发。用系统自带的 afconvert，它只认文件，不认管道。
    """
    try:
        with tempfile.TemporaryDirectory(prefix="hearlate-") as folder:
            source, target = Path(folder, "audio.wav"), Path(folder, "audio.m4a")
            source.write_bytes(wav)
            subprocess.run(
                [AFCONVERT, "-f", "m4af", "-d", "aac", "-b", "48000", str(source), str(target)],
                check=True,
                capture_output=True,
                timeout=60,
            )
            return target.read_bytes() or None
    except (OSError, subprocess.SubprocessError) as e:
        log("finalize", f"compress failed, sending WAV: {describe(e)}")
        return None


def pack(endpoint, audio):
    """返回（内容、文件名、类型）。"""
    wav = to_wav(audio)
    if endpoint.options.get("upload") != "wav" and len(wav) > 64000:
        if small := compress_audio(wav):
            return small, "audio.m4a", "audio/mp4"
    return wav, "audio.wav", "audio/wav"


def multipart(fields, payload, filename, mime):
    boundary = f"----hearlate{time.time_ns()}"
    parts = [
        f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode()
        for k, v in fields
    ]
    parts.append(
        f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{filename}"\r\n'
        f"Content-Type: {mime}\r\n\r\n".encode()
        + payload
        + b"\r\n"
    )  # file 必须放最后
    parts.append(f"--{boundary}--\r\n".encode())
    return b"".join(parts), "multipart/form-data; boundary=" + boundary


# ---------------------------------------------------------------- 解析返回内容


def timed(items, text, *, key="text", who=None):
    """校验逐词（或逐段）时间。有字却没有时间算残缺，不能悄悄丢掉。"""
    out = []
    for item in items or []:
        if not isinstance(item, dict) or not isinstance(value := item.get(key), str):
            raise ValueError("无效的词条")
        if not value.strip():
            continue
        try:
            start, end = float(item["start"]), float(item["end"])
        except (KeyError, TypeError, ValueError) as exc:
            raise ValueError("云端缺少逐词时间") from exc
        if not (0 <= start <= end and math.isfinite(end)):
            raise ValueError("逐词时间无效")
        word = {"text": value, "start": start, "end": end}
        if who and item.get(who) is not None:
            word["who"] = str(item[who])
        out.append(word)
    if not out and (not isinstance(text, str) or text.strip()):
        raise ValueError("云端返回的内容不完整")
    return out


_SENTENCE = re.compile(r".+?(?:[.?!]+[\"')\]]*(?=\s|$)|[。？！]+[”’」』）]*|$)", re.S)


def spread(text, seconds):
    """只有文字没有时间时，按字数把句子摊到这一段里。段很短，误差在几秒内。"""
    if not isinstance(text, str):
        raise ValueError("云端返回的内容不完整")
    sentences = [s.strip() for s in _SENTENCE.findall(text) if s.strip()]
    total, position, out = sum(map(len, sentences)) or 1, 0.0, []
    for sentence in sentences:
        length = seconds * len(sentence) / total
        out.append({"text": sentence, "start": position, "end": position + length})
        position += length
    return out


# ---------------------------------------------------------------- 各家接口


def xai(cfg, endpoint, key, audio, language, timeout):
    fields = [("model", endpoint.model)]
    if language != "auto":
        fields.append(("language", language))
    fields += [("keyterm", t) for t in keyterms(cfg)]
    data, mime = multipart(fields, *pack(endpoint, audio))
    headers = {"Authorization": "Bearer " + key, "Content-Type": mime}
    reply = cloud.fetch(endpoint.base_url + "/stt", headers, data, timeout=timeout)
    return timed(reply.get("words"), reply.get("text"))


def openai(cfg, endpoint, key, audio, language, timeout):
    """OpenAI 和兼容它的服务。提示词和时间的写法各家不同，按 providers.json 里的 hints、timing 走。"""
    hints, timing = endpoint.options.get("hints"), endpoint.options.get("timing", "words")
    terms = [re.sub(r"[<>\r\n]", " ", t).strip() for t in keyterms(cfg)]
    fields = [("model", endpoint.model)]
    if hints == "keywords":
        # gpt-transcribe 用 languages[] 代替 language，两个不能同时发
        if language != "auto":
            fields.append(("languages[]", language))
        fields += [("keywords[]", t) for t in terms if t]
    else:
        # Mistral 指定语言后就不给时间，时间更要紧
        if language != "auto" and hints != "context_bias":
            fields.append(("language", language))
        if hints == "context_bias":
            fields += [("context_bias", re.sub(r"[\s,]+", "_", t)) for t in terms if t]
        elif hints == "prompt" and terms:
            fields.append(("prompt", ", ".join(terms)[:400]))
    if timing == "words":
        fields += [
            ("response_format", "verbose_json"),
            ("timestamp_granularities[]", "word"),
            ("timestamp_granularities[]", "segment"),
        ]
    elif timing == "segments":
        fields.append(("timestamp_granularities", "segment"))
    data, mime = multipart(fields, *pack(endpoint, audio))
    headers = {"Content-Type": mime, **({"Authorization": "Bearer " + key} if key else {})}
    reply = cloud.fetch(endpoint.base_url + "/audio/transcriptions", headers, data, timeout=timeout)
    text = reply.get("text")
    # Whisper 的逐词结果不带标点，断不了句，所以优先用分段结果
    if reply.get("segments"):
        return timed(reply["segments"], text)
    if reply.get("words"):
        return timed(reply["words"], text, key="word" if "word" in reply["words"][0] else "text")
    return spread(text, len(audio) / SR)


def deepgram(cfg, endpoint, key, audio, language, timeout):
    query = [
        ("model", endpoint.model),
        ("smart_format", "true"),
        ("punctuate", "true"),
        ("language", "multi" if language == "auto" else language),
    ]
    query += [("keyterm", t) for t in keyterms(cfg)]
    if can_diarize(cfg):
        query.append(("diarize_model", "latest"))
    payload, _, mime = pack(endpoint, audio)
    headers = {"Authorization": "Token " + key, "Content-Type": mime}
    url = f"{endpoint.base_url}/listen?{urlencode(query)}"
    reply = cloud.fetch(url, headers, payload, timeout=timeout)
    best = reply["results"]["channels"][0]["alternatives"][0]
    words = [
        {**w, "text": w.get("punctuated_word") or w.get("word")} if isinstance(w, dict) else w
        for w in best.get("words") or []
    ]
    return timed(words, best.get("transcript"), who="speaker")


def elevenlabs(cfg, endpoint, key, audio, language, timeout):
    fields = [
        ("model_id", endpoint.model),
        ("timestamps_granularity", "word"),
        ("tag_audio_events", "false"),
        ("diarize", "true" if can_diarize(cfg) else "false"),
    ]
    if language != "auto":
        fields.append(("language_code", language))
    fields += [("keyterms", t) for t in keyterms(cfg)]
    data, mime = multipart(fields, *pack(endpoint, audio))
    headers = {"xi-api-key": key, "Content-Type": mime}
    reply = cloud.fetch(endpoint.base_url + "/speech-to-text", headers, data, timeout=timeout)
    words = [w for w in reply.get("words") or [] if not isinstance(w, dict) or w.get("type") == "word"]
    return timed(words, reply.get("text"), who="speaker_id")


def assemblyai(cfg, endpoint, key, audio, language, timeout):
    """先上传，再提交任务，然后等结果。"""
    payload, _, _ = pack(endpoint, audio)
    headers = {"Authorization": key, "Content-Type": "application/json"}
    upload = {**headers, "Content-Type": "application/octet-stream"}
    source = cloud.fetch(endpoint.base_url + "/upload", upload, payload, timeout=timeout)["upload_url"]
    # 主模型不支持的语种由 universal-2 接手
    job = {
        "audio_url": source,
        "speech_models": list(dict.fromkeys([endpoint.model, "universal-2"])),
        "speaker_labels": can_diarize(cfg),
        **({"language_detection": True} if language == "auto" else {"language_code": language}),
    }
    if terms := keyterms(cfg):
        job["keyterms_prompt"] = terms
    url = endpoint.base_url + "/transcript"
    reply = cloud.fetch(url, headers, json.dumps(job).encode(), timeout=timeout)
    url, deadline = f"{url}/{reply['id']}", time.monotonic() + max(timeout, len(audio) / SR)
    while reply["status"] in ("queued", "processing"):
        if time.monotonic() > deadline:
            raise TimeoutError("等结果超时")
        time.sleep(POLL)
        reply = cloud.fetch(url, headers, timeout=timeout)
    if reply["status"] != "completed":
        if "no spoken audio" in str(reply.get("error", "")):
            return []
        raise ValueError("云端没有完成识别")
    words = [
        {**w, "start": w["start"] / 1000, "end": w["end"] / 1000} if isinstance(w, dict) else w
        for w in reply.get("words") or []
    ]
    return timed(words, reply.get("text") or "", who="speaker")


def qwen(cfg, endpoint, key, audio, language, timeout):
    """千问语音走聊天接口，音频放在消息里，不给时间。"""
    payload, _, mime = pack(endpoint, audio)
    data = f"data:{mime};base64,{base64.b64encode(payload).decode()}"
    messages = [{"role": "user", "content": [{"type": "input_audio", "input_audio": {"data": data}}]}]
    if terms := keyterms(cfg):
        messages.insert(0, {"role": "system", "content": [{"type": "text", "text": "，".join(terms)}]})
    options = {"enable_itn": True, **({} if language == "auto" else {"language": language})}
    body = {"model": endpoint.model, "messages": messages, "asr_options": options}
    headers = {"Authorization": "Bearer " + key, "Content-Type": "application/json"}
    url = endpoint.base_url + "/chat/completions"
    reply = cloud.fetch(url, headers, json.dumps(body).encode(), timeout=timeout)
    return spread(reply["choices"][0]["message"]["content"], len(audio) / SR)


POLL = 2  # 隔几秒问一次 AssemblyAI 好了没有


def on_this_mac(cfg, _endpoint, _key, audio, language, timeout):
    return system.transcribe(audio, language, ", ".join(keyterms(cfg)), timeout)


ADAPTERS = {
    "xai": xai,
    "openai": openai,
    "deepgram": deepgram,
    "elevenlabs": elevenlabs,
    "assemblyai": assemblyai,
    "qwen": qwen,
    "system": on_this_mac,
}


def transcribe(cfg, audio, language, timeout=120, retries=1, stage="final"):
    """把一段 16kHz 单声道音频（float32）交给配置里选的那一家。"""
    endpoint = providers.speech(cfg, stage)
    if endpoint.api not in ADAPTERS:
        raise ValueError(f"{endpoint.name} 不是云端识别")
    if endpoint.id in providers.ON_DEVICE:
        key = ""
    elif not endpoint.base_url or not endpoint.model:
        raise cloud.PermanentError(f"请先填写 {endpoint.name} 的服务地址和模型")
    else:
        key = cloud.read_key(endpoint)
    adapter = ADAPTERS[endpoint.api]

    def call():
        try:
            words = adapter(cfg, endpoint, key, audio, language or "auto", timeout)
            cloud.USAGE.add_audio(endpoint, len(audio) / SR)
            return words
        except (KeyError, IndexError, TypeError, AttributeError) as exc:
            raise ValueError("云端返回的内容不完整") from exc

    return cloud._with_retries(call, retries)
