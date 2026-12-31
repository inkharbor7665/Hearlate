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
from urllib.parse import quote, urlencode

import numpy as np

from . import cloud, i18n, providers, system, text
from .audio import AFCONVERT, SR
from .config import UserValueError, describe, log
from .i18n import t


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
            raise ValueError(t("无效的词条"))
        if not value.strip():
            continue
        try:
            start, end = float(item["start"]), float(item["end"])
        except (KeyError, TypeError, ValueError) as exc:
            raise ValueError(t("云端缺少逐词时间")) from exc
        if not (0 <= start <= end and math.isfinite(end)):
            raise ValueError(t("逐词时间无效"))
        word = {"text": value, "start": start, "end": end}
        if who and item.get(who) is not None:
            word["who"] = str(item[who])
        out.append(word)
    if not out and (not isinstance(text, str) or text.strip()):
        raise ValueError(t("云端返回的内容不完整"))
    return out


_SENTENCE = re.compile(r".+?(?:[.?!]+[\"')\]]*(?=\s|$)|[。？！]+[”’」』）]*|$)", re.S)


def spread(text, seconds):
    """只有文字没有时间时，按字数把句子摊到这一段里。段很短，误差在几秒内。"""
    if not isinstance(text, str):
        raise ValueError(t("云端返回的内容不完整"))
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


# Mistral 的 2 代识别模型，热词只收不带空格的单个词。3 代按原样带空格写
VOXTRAL_2 = ("voxtral-mini-latest", "voxtral-mini-2602", "voxtral-mini-transcribe-26-02")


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
        # Mistral 2 代指定语言后就不给时间，时间更要紧。3 代的文档没写两样能不能一起用，先照旧不发
        if language != "auto" and hints != "context_bias":
            fields.append(("language", language))
        if hints == "context_bias":
            gap = "_" if endpoint.model in VOXTRAL_2 else " "
            fields += [("context_bias", re.sub(r"[\s,]+", gap, t)) for t in terms if t]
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


def _wait(url, headers, reply, audio, timeout):
    """任务提交后隔一会儿问一次，直到有结果。"""
    deadline = time.monotonic() + max(timeout, len(audio) / SR)
    while reply["status"] in ("queued", "processing"):
        if time.monotonic() > deadline:
            raise TimeoutError(t("等结果超时"))
        time.sleep(POLL)
        reply = cloud.fetch(url, headers, timeout=timeout)
    return reply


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
    reply = _wait(f"{url}/{reply['id']}", headers, reply, audio, timeout)
    if reply["status"] != "completed":
        if "no spoken audio" in str(reply.get("error", "")):
            return []
        raise ValueError(t("云端没有完成识别"))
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


def glue(tokens):
    """Soniox 给的是词的碎片：「Hel」「lo」「 world」「.」。带空格开头的才是新词，中文、日文每个字算一个词。"""
    out = []
    for token in tokens:
        piece = token["text"]
        if not piece.strip():
            if out:
                out[-1]["text"] += " "  # 单独来的空格，说明上一个词完了
            continue
        same = out and out[-1].get("speaker") == token.get("speaker")
        first = piece[0]
        if same and not (first.isspace() or out[-1]["text"][-1].isspace() or text.starts_alone(first)):
            out[-1] = {**out[-1], "text": out[-1]["text"] + piece, "end": token["end_ms"] / 1000}
        else:
            who = {"speaker": token["speaker"]} if "speaker" in token else {}
            out.append(
                {"text": piece, "start": token["start_ms"] / 1000, "end": token["end_ms"] / 1000, **who}
            )
    return [{**w, "text": w["text"].strip()} for w in out]


def soniox(cfg, endpoint, key, audio, language, timeout):
    """先传文件，再提交任务，然后等结果。结果拿到后把文件和记录都删掉，不留在对方那里。"""
    headers = {"Authorization": "Bearer " + key}
    as_json = {**headers, "Content-Type": "application/json"}
    data, mime = multipart([], *pack(endpoint, audio))
    upload = {**headers, "Content-Type": mime}
    file = cloud.fetch(endpoint.base_url + "/files", upload, data, timeout=timeout)["id"]
    leftovers = [f"{endpoint.base_url}/files/{quote(file, safe='')}"]
    try:
        job = {
            "model": endpoint.model,
            "file_id": file,
            "enable_speaker_diarization": can_diarize(cfg),
            **({} if language == "auto" else {"language_hints": [language]}),
        }
        if terms := keyterms(cfg):
            job["context"] = {"terms": terms}
        url = endpoint.base_url + "/transcriptions"
        reply = cloud.fetch(url, as_json, json.dumps(job).encode(), timeout=timeout)
        url = f"{url}/{quote(reply['id'], safe='')}"
        leftovers.insert(0, url)
        if _wait(url, headers, reply, audio, timeout)["status"] != "completed":
            raise ValueError(t("云端没有完成识别"))
        result = cloud.fetch(url + "/transcript", headers, timeout=timeout)
        return timed(glue(result["tokens"]), result["text"], who="speaker")
    finally:
        for item in leftovers:
            cloud.discard(item, headers)


# Gemini 要带地区的语言代码
GEMINI = {
    "zh": "cmn-Hans-CN",
    "en": "en-US",
    "ja": "ja-JP",
    "ko": "ko-KR",
    "pt": "pt-BR",
    "es": "es-419",
}
GEMINI |= {"fr": "fr-FR", "de": "de-DE", "it": "it-IT", "nl": "nl-NL", "ru": "ru-RU", "pl": "pl-PL"}
GEMINI |= {"tr": "tr-TR", "ar": "ar-EG", "hi": "hi-IN", "th": "th-TH", "vi": "vi-VN", "id": "id-ID"}


def _punctuated(content):
    """词的位置按 UTF-8 字节算。两个词之间的标点归前一个词，开引号、开括号归后一个词。"""
    raw, marks = content["text"].encode(), content.get("annotations") or []
    marks = [m for m in marks if m.get("type") == "word_info"]
    out = [
        {"text": m["text"], "start": _offset(m), "end": _offset(m, "end"), "who": m.get("speaker")}
        for m in marks
    ]
    spans = [(m.get("start_index"), m.get("end_index")) for m in marks]
    if not spans or not all(isinstance(a, int) and isinstance(b, int) for a, b in spans):
        return out
    ends = [*(a for a, _ in spans[1:]), len(raw)]
    before = raw[: spans[0][0]].decode(errors="ignore").strip()
    for word, (start, end), after in zip(out, spans, ends, strict=True):
        gap = raw[end:after].decode(errors="ignore")
        tail = gap.split(maxsplit=1)[0] if gap and not gap[0].isspace() else ""
        word["text"] = before + raw[start:end].decode(errors="ignore") + tail
        before = gap[len(tail) :].strip()
    return out


def _offset(mark, side="start"):
    """时间写成「1.250s」。零秒可能省略不写，只有结束时间不能缺。"""
    value = mark[f"{side}_offset"] if side == "end" else mark.get("start_offset") or "0s"
    return float(value.removesuffix("s"))


def gemini(cfg, endpoint, key, audio, language, timeout):
    """专门的识别模型。store 关掉，不让服务商留着这次的声音和文字。"""
    payload, _, mime = pack(endpoint, audio)
    mode = {"type": "verbatim", "timestamp_granularities": ["word"]}
    if can_diarize(cfg):
        mode["diarization_mode"] = "speaker"
    config = {"mode": mode, "language_codes": [GEMINI[language]] if language in GEMINI else []}
    if terms := keyterms(cfg):
        config["custom_vocabulary"] = terms
    sound = {
        "type": "audio",
        "data": base64.b64encode(payload).decode(),
        "mime_type": mime.replace("audio/mp4", "audio/m4a"),
    }
    body = {
        "model": endpoint.model,
        "input": [sound],
        "generation_config": {"transcription_config": config},
        "store": False,
    }
    headers = {"x-goog-api-key": key, "Content-Type": "application/json"}
    url = endpoint.base_url + "/interactions"
    reply = cloud.fetch(url, headers, json.dumps(body).encode(), timeout=timeout)
    if reply["status"] != "completed":
        raise ValueError(t("云端没有完成识别"))
    parts = [
        part
        for step in reply.get("steps") or []
        if step.get("type") == "model_output"
        for part in step.get("content") or []
        if part.get("type") == "text"
    ]
    whole = " ".join(part["text"] for part in parts)
    words = [word for part in parts for word in _punctuated(part)]
    return timed(words, whole, who="who") if words else spread(whole, len(audio) / SR)


POLL = 2  # 隔几秒问一次好了没有


def on_this_mac(cfg, _endpoint, _key, audio, language, timeout):
    return system.transcribe(audio, language, ", ".join(keyterms(cfg)), timeout)


ADAPTERS = {
    "xai": xai,
    "openai": openai,
    "deepgram": deepgram,
    "elevenlabs": elevenlabs,
    "assemblyai": assemblyai,
    "qwen": qwen,
    "soniox": soniox,
    "gemini": gemini,
    "system": on_this_mac,
}


def transcribe(cfg, audio, language, timeout=120, retries=1, stage="final", *, key=None):
    """把一段 16kHz 单声道音频（float32）交给配置里选的那一家。"""
    endpoint = providers.speech(cfg, stage)
    if endpoint.api not in ADAPTERS:
        raise UserValueError(t("{0} 不是云端识别", i18n.provider_name(endpoint.name)))
    if endpoint.id in providers.ON_DEVICE:
        key = ""
    elif not endpoint.base_url or not endpoint.model:
        raise cloud.PermanentError(
            t("请先填写 {0} 的服务地址和模型", i18n.provider_name(endpoint.name)), user_facing=True
        )
    elif key is None:
        key = cloud.read_key(endpoint)
    adapter = ADAPTERS[endpoint.api]

    def call():
        try:
            words = adapter(cfg, endpoint, key, audio, language or "auto", timeout)
            cloud.USAGE.add_audio(endpoint, len(audio) / SR)
            return words
        except (KeyError, IndexError, TypeError, AttributeError) as exc:
            raise ValueError(t("云端返回的内容不完整")) from exc

    return cloud._with_retries(call, retries)
