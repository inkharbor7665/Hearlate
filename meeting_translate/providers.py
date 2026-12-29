"""服务商清单。providers.json 由 Swift 和 Python 共用，这里把用户配置和清单合成一次调用需要的参数。

用户配置里留空的项用清单里的默认值；填了就以用户的为准。新增一家兼容 OpenAI 的服务只要改 providers.json。
"""

import json
from dataclasses import dataclass, field
from pathlib import Path
from urllib.parse import urlsplit

from .i18n import t


def _user_value(message):
    from .config import UserValueError

    return UserValueError(message)


_HERE = Path(__file__)
REGISTRY = json.loads(_HERE.with_name("providers.json").read_text(encoding="utf-8"))
CHAT, SPEECH = REGISTRY["chat"], REGISTRY["speech"]
TRANSLATORS = REGISTRY["translators"]  # 免费路线的翻译，不用密钥，只会翻译
LANGUAGES = json.loads(_HERE.with_name("languages.json").read_text(encoding="utf-8"))
LANGUAGE_NAMES = {item["code"]: item["name"] for item in LANGUAGES}
# 译文分简体和繁体，会议语言不分
TARGETS = {
    "zh-Hans": ("简体中文", "Simplified Chinese (简体中文)"),
    "zh-Hant": ("繁体中文", "Traditional Chinese (繁體中文)"),
    **{item["code"]: (item["name"], item["english"]) for item in LANGUAGES if item["code"] != "zh"},
}
ON_DEVICE = {"whisper", "system"}  # 在本机识别，没有地址和密钥
# 服务路线：免费、自带 API、购买额度。留空按自带 API，老配置不用改
ROUTES = ("free", "own_keys")
LOCAL_HOSTS = {"localhost", "127.0.0.1", "::1"}


@dataclass(frozen=True)
class Endpoint:
    """一次调用需要的全部参数。不含密钥，可以写进日志。"""

    id: str
    name: str
    api: str
    base_url: str
    key_service: str
    env: str
    key_optional: bool
    model: str = ""
    options: dict = field(default_factory=dict)


def check_url(url):
    """密钥和会议内容会发到这个地址：只许 HTTPS，本机服务可以用 HTTP。"""
    parts = urlsplit(url)
    if (
        not parts.hostname
        or (parts.scheme != "https" and not (parts.scheme == "http" and parts.hostname in LOCAL_HOSTS))
        or parts.username is not None
        or parts.password is not None
        or parts.query
        or parts.fragment
    ):
        raise _user_value(t("服务地址应为不含凭据和查询参数的 HTTPS 地址（本机服务可以用 HTTP）"))
    return url.rstrip("/")


def route(cfg):
    return cfg.get("service_route") or "own_keys"


def chat_id(cfg):
    """旧配置只有 chat_base_url，没有服务商：地址认得出就用那一家，认不出当作其他兼容服务。"""
    name = cfg.get("chat_provider", "")
    if name:
        return name
    host = urlsplit(cfg.get("chat_base_url", "")).hostname
    if not host:
        return "deepseek"
    return next((k for k, v in CHAT.items() if urlsplit(v["base_url"]).hostname == host), "custom")


def chat(cfg, role="final", provider=None):
    """role 是 live、final 或 summary。provider 指定备用服务商时，不套用主服务商的自定义地址和模型。"""
    name = provider or chat_id(cfg)
    if name not in CHAT:
        raise _user_value(t("翻译服务商无效"))
    preset = CHAT[name]
    own = {} if provider else cfg
    model = own.get(f"{role}_model") or preset[f"{role}_model"]
    if provider and provider == cfg.get("fallback_provider"):
        model = cfg.get("fallback_model") or model
    return Endpoint(
        id=name,
        name=preset["name"],
        api=preset.get("api", "openai"),
        base_url=(own.get("chat_base_url") or preset["base_url"]).rstrip("/"),
        key_service=own.get("chat_key_service") or preset["key_service"],
        env=preset["env"],
        key_optional=preset.get("key_optional", False),
        model=model,
        options={k: preset[k] for k in ("limit_field", "fast", "deep") if k in preset},
    )


def speech(cfg, stage="final"):
    """stage 是 live 或 final，两个阶段可以用不同的服务商。"""
    name = cfg.get(f"{stage}_asr") or "xai"
    if name not in SPEECH:
        raise _user_value(t("识别服务商无效"))
    preset = SPEECH[name]
    live = stage == "live"
    model = cfg.get("stt_live_model" if live else "stt_model")
    if live and not model and preset["model"] == preset["live_model"]:
        model = cfg.get("stt_model") if cfg.get("final_asr") == name else ""
    custom_url = cfg.get("stt_base_url", "")
    # 自定义地址只属于一家：优先给「其他兼容服务」，其次给会后识别那一家，免得把别家的密钥发过去
    stages = [cfg.get("final_asr"), cfg.get("live_asr")]
    owner = name == (
        "custom" if "custom" in stages else next((s for s in stages if s not in ON_DEVICE), None)
    )
    return Endpoint(
        id=name,
        name=preset["name"],
        api=preset["api"],
        base_url=(custom_url if custom_url and owner else preset["base_url"]).rstrip("/"),
        key_service=(cfg.get("keychain_service") if name == "xai" else "") or preset["key_service"],
        env=preset["env"],
        key_optional=preset.get("key_optional", False),
        model=model or preset["live_model" if live else "model"],
        options={
            k: preset[k] for k in ("timing", "hints", "upload", "diarize", "stream") if k in preset
        },
    )


def standard_providers():
    """支持一条龙「快速连接」的服务商：识别和翻译同一家、共用一把密钥且都有默认模型。"""
    eligible = [
        name
        for name, c in CHAT.items()
        if (s := SPEECH.get(name))
        and not c.get("key_optional")
        and not s.get("key_optional")
        and c.get("base_url")
        and s.get("base_url")
        and c.get("key_service")
        and c["key_service"] == s.get("key_service")
        and all(c.get(k) for k in ("live_model", "final_model", "summary_model"))
        and all(s.get(k) for k in ("model", "live_model"))
    ]
    priority = ("xai", "openai", "gemini", "qwen", "groq", "mistral")
    order = {name: i for i, name in enumerate(priority)}
    return sorted(eligible, key=lambda name: (order.get(name, len(order)), eligible.index(name)))


def free_route(cfg):
    """免费路线：识别用 Mac 自带的，翻译由用户从 TRANSLATORS 里选，不写纪要，不用任何密钥。
    service_route 没写或为空，是用自己的密钥。"""
    return cfg.get("service_route") == "free"


def free_translator(cfg):
    """免费路线用哪一种翻译，没选是 apple。别的路线返回空。"""
    return (cfg.get("free_translator") or "apple") if free_route(cfg) else ""


def validate(cfg):
    """启动时一次查清，免得会议开到一半才发现配置不能用。"""
    if route(cfg) not in ROUTES:
        raise _user_value(t("service_route 无效"))
    if cfg.get("chat_provider") and cfg["chat_provider"] not in CHAT:
        raise _user_value(t("chat_provider 无效"))
    if cfg.get("fallback_provider") and cfg["fallback_provider"] not in CHAT:
        raise _user_value(t("fallback_provider 无效"))
    if cfg.get("free_translator") and cfg["free_translator"] not in TRANSLATORS:
        raise _user_value(t("free_translator 无效"))
    if any(cfg[name] not in SPEECH for name in ("live_asr", "final_asr")):
        raise _user_value(t("识别服务商无效"))
    if cfg["language"] != "auto" and cfg["language"] not in LANGUAGE_NAMES:
        raise _user_value(t("会议语言无效"))
    if cfg["target_language"] not in TARGETS:
        raise _user_value(t("译文语言无效"))
    for key in ("chat_base_url", "stt_base_url"):
        if cfg.get(key):
            check_url(cfg[key])


def same_language(source, target):
    """会议语言和译文语言一样时不用翻。简体和繁体之间仍要转换，所以繁体不算一样。"""
    return source == target or (source == "zh" and target == "zh-Hans")


def target_name(cfg):
    return TARGETS[cfg.get("target_language", "zh-Hans")][0]


def target_english(cfg):
    return TARGETS[cfg.get("target_language", "zh-Hans")][1]
