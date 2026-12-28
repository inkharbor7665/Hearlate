"""从环境或钥匙串读取访问凭据，调用聊天接口，并提供各家识别共用的网络和断句工具。"""

import json
import os
import subprocess
import threading
import time
import urllib.error
import urllib.request

from . import i18n, privacy, providers
from .config import describe, log
from .i18n import t


def keychain_key(service, env_name=""):
    """从钥匙串取 key；测试时可以用环境变量顶替。"""
    k = os.environ.get(env_name, "") if env_name else ""
    if not k:
        file = os.environ.get("MEETING_KEYCHAIN", "")  # 开发和测试时用的临时钥匙串
        p = subprocess.run(
            [
                "/usr/bin/security",
                "find-generic-password",
                "-s",
                service,
                "-w",
                *([file] if file else []),
            ],
            check=False,
            capture_output=True,
            text=True,
        )
        k = p.stdout.strip() if p.returncode == 0 else ""
    return k


class ServiceError(RuntimeError):
    """云端请求失败。status 是 HTTP 错误码，写进日志用。"""

    user_facing = False

    def __init__(self, message, status=None, *, user_facing=None):
        super().__init__(message)
        self.status = status
        if user_facing is not None:
            self.user_facing = user_facing


class PermanentError(ServiceError):
    """重试也没用的错误。"""


class MissingKeyError(PermanentError):
    """没有配置密钥。"""

    user_facing = True


class RejectedError(PermanentError):
    """服务说请求内容有问题（400、422）。去掉可选参数后也许能过。"""


def read_key(endpoint):
    """取这一家的密钥。本机服务可以没有密钥。"""
    key = keychain_key(endpoint.key_service, endpoint.env)
    if not key and not endpoint.key_optional:
        raise MissingKeyError(
            t(
                "请配置 {0} 的密钥（钥匙串服务名 {1}）",
                i18n.provider_name(endpoint.name),
                endpoint.key_service,
            )
        )
    return key


def _with_retries(fn, retries):
    last = None
    for attempt in range(retries):
        try:
            return fn()
        except urllib.error.HTTPError as e:
            last = ServiceError(f"HTTP {e.code}", e.code)
            if e.code in (400, 422):
                raise RejectedError(f"HTTP {e.code}", e.code) from e
            if e.code in (401, 402, 403, 404, 413):
                raise PermanentError(f"HTTP {e.code}", e.code) from e
        except (OSError, KeyError, IndexError, ValueError, TypeError) as e:
            last = e
        if attempt + 1 < retries:
            time.sleep(2 * (attempt + 1))
    raise last


def fetch(url, headers, data=None, timeout=120):
    """发一次请求，返回 JSON。不跟着跳转走，免得把密钥带到别的地址。"""
    request = urllib.request.Request(url, data=data, headers=headers)
    with _opener.open(request, timeout=timeout) as r:
        return json.load(r)


def discard(url, headers):
    """删掉传到服务商那里的文件。删不掉只记一笔，不影响已经拿到的结果。"""
    request = urllib.request.Request(url, headers=headers, method="DELETE")
    try:
        with _opener.open(request, timeout=20):
            pass
    except OSError as exc:
        log("finalize", f"remote file not deleted: {describe(exc)}")


class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


_opener = urllib.request.build_opener(_NoRedirect)


class Usage:
    """这场会议在每家用了多少：识别多少秒，读写多少 token。各家价格常变，所以只记用量，不算钱。"""

    def __init__(self):
        self.lock, self.audio, self.tokens = threading.Lock(), {}, {}

    def clear(self):
        with self.lock:
            self.audio, self.tokens = {}, {}

    def add_audio(self, endpoint, seconds):
        name = " · ".join(filter(None, [endpoint.name, endpoint.model]))
        with self.lock:
            self.audio[name] = self.audio.get(name, 0) + seconds

    def add_tokens(self, endpoint, reply):
        usage = reply.get("usage") if isinstance(reply, dict) else None
        if not isinstance(usage, dict):
            return
        read = usage.get("prompt_tokens", usage.get("input_tokens"))
        wrote = usage.get("completion_tokens", usage.get("output_tokens"))
        name = " · ".join(filter(None, [endpoint.name, endpoint.model]))
        with self.lock:
            before = self.tokens.get(name, [0, 0])
            self.tokens[name] = [
                old + (new if isinstance(new, int) else 0)
                for old, new in zip(before, (read, wrote), strict=True)
            ]

    def report(self):
        with self.lock:
            return {
                "audio_seconds": {k: round(v, 1) for k, v in self.audio.items()},
                "tokens": {k: {"input": a, "output": b} for k, (a, b) in self.tokens.items()},
            }


USAGE = Usage()

# ---------------------------------------------------------------- 翻译和纪要


def auth_headers(endpoint, key):
    if endpoint.api == "anthropic":
        return {"x-api-key": key, "anthropic-version": "2023-06-01"}
    return {"Authorization": "Bearer " + key} if key else {}


def chat_body(endpoint, messages, *, json_mode, thinking, max_tokens, plain=False):
    """按服务商的格式拼请求。plain=True 时只留必需的字段，给不认识可选参数的服务用。"""
    options = endpoint.options
    extra = {} if plain else dict(options.get("deep" if thinking else "fast", {}))
    if endpoint.api == "anthropic":
        system = "\n\n".join(m["content"] for m in messages if m["role"] == "system")
        turns = [m for m in messages if m["role"] != "system"]
        return {
            "model": endpoint.model,
            "max_tokens": max_tokens,
            "system": system,
            "messages": turns,
            **extra,
        }
    limit = options.get("limit_field", "max_tokens")
    body = {"model": endpoint.model, "messages": messages, limit: max_tokens, **extra}
    if json_mode and not plain:
        body["response_format"] = {"type": "json_object"}
    return body


def chat_text(endpoint, reply):
    """取出回答正文。被截断或空白都算失败，不能当成完整结果存下来。"""
    if endpoint.api == "anthropic":
        value = "".join(b["text"] for b in reply["content"] if b.get("type") == "text")
        cut = reply.get("stop_reason") in ("max_tokens", "refusal")
    else:
        choice = reply["choices"][0]
        value = choice["message"]["content"]
        cut = choice.get("finish_reason") == "length"
    if cut or not isinstance(value, str) or not value.strip():
        raise ValueError(t("服务返回空白或截断内容"))
    return value


def _read(endpoint, reply):
    USAGE.add_tokens(endpoint, reply)  # 回答不能用也照样计费，先记下来
    return chat_text(endpoint, reply)


def ask(endpoint, messages, *, timeout, retries, json_mode, thinking, max_tokens, key=None):
    if not endpoint.model:
        raise PermanentError(
            t("请先为 {0} 选择模型", i18n.provider_name(endpoint.name)), user_facing=True
        )
    if not endpoint.base_url:
        raise PermanentError(
            t("请先填写 {0} 的服务地址", i18n.provider_name(endpoint.name)), user_facing=True
        )
    headers = {
        **auth_headers(endpoint, read_key(endpoint) if key is None else key),
        "Content-Type": "application/json",
    }
    url = endpoint.base_url + ("/messages" if endpoint.api == "anthropic" else "/chat/completions")

    def attempt(plain):
        body = chat_body(
            endpoint,
            messages,
            json_mode=json_mode,
            thinking=thinking,
            max_tokens=max_tokens,
            plain=plain,
        )
        data = json.dumps(body).encode()
        return _with_retries(
            lambda: _read(endpoint, fetch(url, headers, data, timeout=timeout)), retries
        )

    try:
        return attempt(False)
    except RejectedError:
        # 同一家的不同型号能接受的参数不一样，自建服务更是如此。只带必需字段再试一次。
        log("finalize", f"chat {endpoint.id}: optional parameters rejected, retrying without them")
        return attempt(True)


def chat(cfg, role, messages, timeout=120, retries=3, json_mode=False, thinking=False, max_tokens=8192):
    """role 是 live、final 或 summary，决定用哪个模型。主服务商失败时改用备用服务商。"""
    if providers.free_route(cfg):  # 所有要用聊天接口的功能都经过这里
        raise PermanentError(
            t(
                "免费路线不写纪要，也不能提问。可以把会议复制给你常用的 AI，或在设置里换成「自带 API」路线"
            ),
            user_facing=True,
        )
    settings = {
        "timeout": timeout,
        "retries": retries,
        "json_mode": json_mode,
        "thinking": thinking,
        "max_tokens": max_tokens,
    }
    main = providers.chat(cfg, role)
    backup = cfg.get("fallback_provider", "")

    def send(endpoint):
        local = providers.urlsplit(endpoint.base_url).hostname in providers.LOCAL_HOSTS
        if local or not cfg.get("hide_numbers"):
            return ask(endpoint, messages, **settings)
        mask = privacy.Mask()
        hidden = [{**m, "content": mask.hide(m["content"])} for m in messages]
        return mask.show(ask(endpoint, hidden, **settings))

    try:
        return send(main)
    except (ServiceError, OSError, ValueError, KeyError, IndexError, TypeError) as e:
        if not backup or backup == main.id:
            raise
        log("finalize", f"chat {main.id} failed ({describe(e)}), using {backup}")
        return send(providers.chat(cfg, role, backup))


def parse_json(text):
    """有的模型会把 JSON 包在代码块里，或在前后加一句话。取出里面的对象。"""
    text = text.strip()
    try:
        return json.loads(text)
    except ValueError:
        start, end = text.find("{"), text.rfind("}")
        if start < 0 or end <= start:
            raise
        return json.loads(text[start : end + 1])


def list_models(endpoint, timeout=15):
    """列出这个密钥能用的模型，给设置窗口的下拉框用。"""
    reply = _with_retries(
        lambda: fetch(
            endpoint.base_url + "/models", auth_headers(endpoint, read_key(endpoint)), timeout=timeout
        ),
        1,
    )
    return sorted(
        {m["id"].removeprefix("models/") for m in reply["data"] if isinstance(m.get("id"), str)}
    )
