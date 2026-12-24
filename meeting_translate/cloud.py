"""从环境或钥匙串读取访问凭据，调用语音识别和聊天接口。"""

import json
import math
import os
import subprocess
import time
import urllib.error
import urllib.request
import wave

import numpy as np

from .audio import SR
from .config import describe, executable, log
from .local import is_hallucination


def keychain_key(service, env_name=""):
    """从钥匙串取 key；测试时可以用环境变量顶替。"""
    k = os.environ.get(env_name, "") if env_name else ""
    if not k:
        p = subprocess.run(
            ["/usr/bin/security", "find-generic-password", "-s", service, "-w"],
            check=False,
            capture_output=True,
            text=True,
        )
        k = p.stdout.strip() if p.returncode == 0 else ""
    return k


class ServiceError(RuntimeError):
    """云端请求失败。status 是 HTTP 错误码，写进日志用。"""

    def __init__(self, message, status=None):
        super().__init__(message)
        self.status = status


class PermanentError(ServiceError):
    """重试也没用的错误。"""


class MissingKeyError(PermanentError):
    """没有配置密钥。"""


def _with_retries(fn, retries):
    last = None
    for attempt in range(retries):
        try:
            return fn()
        except urllib.error.HTTPError as e:
            last = ServiceError(f"HTTP {e.code}", e.code)
            if e.code in (400, 401, 402, 403, 404, 413, 422):
                raise PermanentError(f"HTTP {e.code}", e.code) from e
        except (OSError, KeyError, IndexError, ValueError, TypeError) as e:
            last = e
        if attempt + 1 < retries:
            time.sleep(2 * (attempt + 1))
    raise last


# ---------------------------------------------------------------- 翻译和纪要（DeepSeek）


def chat(cfg, model, messages, timeout=120, retries=3, json_mode=False, thinking=False, max_tokens=8192):
    """调 OpenAI 兼容的聊天接口（现在是 DeepSeek）。thinking=False 时关掉「先思考」，求快。"""
    service = cfg["chat_key_service"]
    key = keychain_key(service, "DEEPSEEK_API_KEY")
    if not key:
        raise MissingKeyError(f"请配置翻译密钥（钥匙串服务名 {service}）")
    body = {"model": model, "messages": messages, "max_tokens": max_tokens}
    if "deepseek" in cfg["chat_base_url"]:
        body["thinking"] = {"type": "enabled" if thinking else "disabled"}
    if not thinking:
        body["temperature"] = 0
    if json_mode:
        body["response_format"] = {"type": "json_object"}
    data = json.dumps(body).encode()
    url = cfg["chat_base_url"].rstrip("/") + "/chat/completions"

    def call():
        req = urllib.request.Request(
            url,
            data=data,
            headers={"Authorization": "Bearer " + key, "Content-Type": "application/json"},
        )
        with urllib.request.urlopen(req, timeout=timeout) as r:
            j = json.load(r)
        choice = j["choices"][0]
        value = choice["message"]["content"]
        if choice.get("finish_reason") == "length" or not isinstance(value, str) or not value.strip():
            raise ValueError("服务返回空白或截断内容")
        return value

    return _with_retries(call, retries)


# ---------------------------------------------------------------- 认字（xAI）


def keyterms(cfg):
    terms = [t.strip() for t in cfg.get("vocabulary", "").split(",")]
    return [t[:50] for t in terms if t][:100]


def compress_audio(pcm, ffmpeg):
    """把 16kHz 单声道 PCM 压成 Opus（每 5 分钟约 1 MB，WAV 要 9.6 MB）。压不成返回 None，调用方改发 WAV。

    上传慢的时候，发 WAV 会超时，所以先压再发。
    """
    try:
        r = subprocess.run(
            [
                ffmpeg,
                "-nostdin",
                "-v",
                "error",
                "-f",
                "s16le",
                "-ar",
                str(SR),
                "-ac",
                "1",
                "-i",
                "pipe:0",
                "-c:a",
                "libopus",
                "-b:a",
                "32k",
                "-application",
                "voip",
                "-f",
                "ogg",
                "pipe:1",
            ],
            input=pcm,
            check=False,
            capture_output=True,
            timeout=60,
        )
    except (OSError, subprocess.SubprocessError) as e:
        log("finalize", f"compress failed, sending WAV: {describe(e)}")
        return None
    if r.returncode != 0 or not r.stdout:
        log("finalize", f"compress failed, sending WAV: ffmpeg exit {r.returncode}")
        return None
    return r.stdout


def xai_stt(cfg, audio, language, timeout=120, retries=1):
    """把一段 16kHz 单声道音频（float32）交给 xAI 认字。返回 [{'text','start','end'}]（秒，相对这段开头）。

    云端明确说没有字（text 是空的）时返回空列表；返回内容残缺时报 ValueError，那里面可能有真说过的话。
    """
    service = cfg["keychain_service"]
    key = keychain_key(service, "XAI_API_KEY")
    if not key:
        raise MissingKeyError(f"请配置识别密钥（钥匙串服务名 {service}）")
    pcm = (np.clip(audio, -1, 1) * 32767).astype("<i2").tobytes()
    payload, filename, mime = compress_audio(pcm, executable(cfg["ffmpeg"])), "audio.ogg", "audio/ogg"
    if payload is None:
        import io

        buf = io.BytesIO()
        with wave.open(buf, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(SR)
            w.writeframes(pcm)
        payload, filename, mime = buf.getvalue(), "audio.wav", "audio/wav"
    fields = [("model", cfg["stt_model"])]
    if language not in (None, "", "auto"):
        fields.append(("language", language))
    fields += [("keyterm", t) for t in keyterms(cfg)]
    boundary = f"----hearlate{time.time_ns()}"
    parts = []
    for k, v in fields:
        parts.append(
            f'--{boundary}\r\nContent-Disposition: form-data; name="{k}"\r\n\r\n{v}\r\n'.encode()
        )
    parts.append(
        f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="{filename}"\r\n'
        f"Content-Type: {mime}\r\n\r\n".encode()
        + payload
        + b"\r\n"
    )  # file 必须放最后
    parts.append(f"--{boundary}--\r\n".encode())
    data = b"".join(parts)

    def call():
        req = urllib.request.Request(
            "https://api.x.ai/v1/stt",
            data=data,
            headers={
                "Authorization": "Bearer " + key,
                "Content-Type": "multipart/form-data; boundary=" + boundary,
            },
        )
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return json.load(r)

    j = _with_retries(call, retries)
    words = []
    for word in j.get("words") or []:
        if not isinstance(word, dict) or not isinstance(word.get("text"), str):
            raise ValueError("无效的词条")
        if not word["text"].strip():
            continue
        try:
            start, end = float(word["start"]), float(word["end"])
        except (KeyError, TypeError, ValueError) as exc:
            raise ValueError("云端缺少逐词时间") from exc
        if not (0 <= start <= end and math.isfinite(end)):
            raise ValueError("逐词时间无效")
        words.append({"text": word["text"], "start": start, "end": end})
    if not words and (not isinstance(j.get("text"), str) or j["text"].strip()):
        raise ValueError("云端返回的内容不完整")
    return words


_NO_SPACE_BEFORE = set(",.;:!?…%)]}»”’。，、；：！？）")


def join_words(words):
    out = ""
    for w in words:
        t = w["text"].strip()
        if not t:
            continue
        if out and t[0] not in _NO_SPACE_BEFORE:
            out += " "
        out += t
    return out


def _ends_sentence(t):
    t = t.rstrip("\"'”’)")
    return t.endswith((".", "?", "!", "。", "？", "！")) and not t.endswith(("...", "…"))


def words_to_segments(words, max_gap=1.0, max_len=25.0):
    """把逐词结果拼成一句一段：句号、问号处断开；停顿超过 1 秒、或一段超过 25 秒也断开。"""
    segs, cur = [], []
    for w in words:
        if cur and (w["start"] - cur[-1]["end"] > max_gap or w["end"] - cur[0]["start"] > max_len):
            segs.append(cur)
            cur = []
        cur.append(w)
        if _ends_sentence(w["text"]):
            segs.append(cur)
            cur = []
    if cur:
        segs.append(cur)
    out = []
    for s in segs:
        text = join_words(s)
        if text and not is_hallucination({"text": text}):
            out.append(
                {"start": s[0]["start"], "end": max(s[-1]["end"], s[0]["start"] + 0.1), "text": text}
            )
    return out
