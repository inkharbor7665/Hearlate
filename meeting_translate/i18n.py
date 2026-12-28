"""Python 后端多语言：与 Swift 共用 meeting_translate/strings.*.json，以中文原文作键。"""

import functools
import json
import os
import re
import subprocess
from pathlib import Path

VALID_LANGS = ("en", "es", "pt-BR", "zh-Hans")
VALID_SETTINGS = ("auto", *VALID_LANGS)
_PLACEHOLDER = re.compile(r"\{(\d+)\}")
_APPLE_TAG = re.compile(r'"([^"]+)"|([A-Za-z][A-Za-z0-9_-]+)')
_HERE = Path(__file__).resolve().parent
_LANGUAGE_ZH = {
    "auto": "自动识别",
    "zh-Hans": "简体中文",
    "zh-Hant": "繁体中文",
    **{
        item["code"]: item["name"]
        for item in json.loads((_HERE / "languages.json").read_text(encoding="utf-8"))
    },
}


def normalize_setting(raw) -> str:
    """无效、空或非字符串的 ui_language 一律按 auto 处理。"""
    if isinstance(raw, str):
        trimmed = raw.strip()
        if trimmed in VALID_SETTINGS:
            return trimmed
    return "auto"


def match(preferred) -> str:
    """按系统首选语言依次匹配：en*、es*、pt*、zh*，都不匹配时用英语。"""
    for tag in preferred or ():
        lower = str(tag).strip().lower()
        if lower == "en" or lower.startswith(("en-", "en_")):
            return "en"
        if lower == "es" or lower.startswith(("es-", "es_")):
            return "es"
        if lower == "pt" or lower.startswith(("pt-", "pt_")):
            return "pt-BR"
        if lower == "zh" or lower.startswith(("zh-", "zh_")):
            return "zh-Hans"
    return "en"


@functools.lru_cache(maxsize=1)
def _system_languages() -> tuple[str, ...]:
    """读取系统首选语言，只读一次，失败就退回英语。"""
    try:
        done = subprocess.run(
            ["/usr/bin/defaults", "read", "-g", "AppleLanguages"],
            check=False,
            capture_output=True,
            text=True,
            timeout=2,
        )
        if done.returncode != 0 or not done.stdout:
            return ()
        return tuple(m[1] or m[2] for m in _APPLE_TAG.finditer(done.stdout))
    except (OSError, subprocess.SubprocessError):
        return ()


def _home() -> Path:
    base = os.getenv("MEETING_HOME") or "~/Library/Application Support/Hearlate"
    return Path(base).expanduser().absolute()


def is_new_install() -> bool:
    """既没有 config.json，也没有会议存档。和 Swift 的 Config.isNewInstall 一致。"""
    home = _home()
    if (home / "config.json").exists():
        return False
    folders = [home / "Archives", home / "录制中"]
    if custom := os.getenv("MEETING_OUTPUT_DIR"):
        folders.append(home / Path(custom).expanduser())
    for folder in folders:
        try:
            if any(not item.name.startswith(".") for item in folder.iterdir()):
                return False
        except OSError:
            pass
    return True


def _config_setting() -> str:
    """直接读 config.json 里的 ui_language，不走 load_config()，避免循环或配置错误导致崩溃。

    全新安装默认简体中文；以前就在用的人没写过 ui_language 时仍跟随系统。
    """
    path = _home() / "config.json"
    try:
        if is_new_install():
            return "zh-Hans"
        if not path.is_file():
            return "auto"
        data = json.loads(path.read_text(encoding="utf-8"))
        if isinstance(data, dict):
            return normalize_setting(data.get("ui_language"))
    except (OSError, ValueError):
        pass
    return "auto"


def resolve(setting=None, env=None, preferred=None) -> str:
    """环境变量优先于配置；两者为空、auto 或无效值时按系统语言匹配。全新安装的默认值见 _config_setting。"""
    if isinstance(env, str) and (trimmed := env.strip()):
        if trimmed in VALID_LANGS:
            return trimmed
        return match(_system_languages() if preferred is None else preferred)
    if isinstance(setting, str) and (trimmed := setting.strip()):
        if trimmed in VALID_LANGS:
            return trimmed
    return match(_system_languages() if preferred is None else preferred)


def language() -> str:
    env = os.environ.get("MEETING_UI_LANG", "")
    if env.strip():
        return resolve(env=env)
    return resolve(setting=_config_setting())


def is_zh(lang=None) -> bool:
    return (lang or language()) == "zh-Hans"


def html_lang(lang=None) -> str:
    cur = lang or language()
    return "zh-CN" if cur == "zh-Hans" else cur


@functools.lru_cache(maxsize=8)
def _table(lang: str) -> dict[str, str]:
    path = _HERE / f"strings.{lang}.json"
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _format(template: str, args: tuple) -> str:
    """单遍替换 {0} {1} 等占位符，避免参数里的花括号被二次替换。"""
    if not args:
        return template
    values = [str(a) for a in args]

    def swap(m):
        idx = int(m[1])
        return values[idx] if 0 <= idx < len(values) else m[0]

    return _PLACEHOLDER.sub(swap, template)


def t(key: str, *args, lang=None) -> str:
    """按当前界面语言取译文；简体中文或缺少译文时返回原文。"""
    cur = lang or language()
    template = key if cur == "zh-Hans" else _table(cur).get(key, key)
    return _format(template, args) if args else template


def join_list(items, lang=None) -> str:
    return t("、", lang=lang).join(items)


def speaker(raw: str, lang=None) -> str:
    """内置发言人称呼按界面语言显示，用户自己起的名字保持原样。与 Swift DisplayText.speaker 一致。"""
    if raw in ("我", "对方", "现场", "发言人"):
        return t(raw, lang=lang)
    for prefix, key in (("对方 ", "对方 {0}"), ("现场 ", "现场 {0}"), ("发言人 ", "发言人 {0}")):
        if raw.startswith(prefix):
            tail = raw[len(prefix) :]
            if tail.isdigit():
                return t(key, tail, lang=lang)
    return raw


def language_name(code: str, lang=None) -> str:
    zh = _LANGUAGE_ZH.get(code)
    return t(zh, lang=lang) if zh else code


def provider_name(name: str, lang=None) -> str:
    return t(name, lang=lang)


def warnings_text(raw: str, lang=None) -> str:
    """把内部中文核对标记翻译成当前界面语言。"""
    if not raw:
        return ""
    return join_list([t(part, lang=lang) for part in raw.split("、") if part], lang=lang)


def note_display(raw: str, lang=None) -> str:
    """显示存档里的 note：把「待补：翻译、纪要」译成当前语言，其余部分原样保留。"""
    if not raw:
        return ""
    cur = lang or language()
    if cur == "zh-Hans":
        return raw
    parts = [p for p in raw.split("；") if p]
    out = []
    for part in parts:
        if part.startswith("待补："):
            items = [
                t("译文" if item == "翻译" else item, lang=cur)
                for item in part.removeprefix("待补：").split("、")
                if item
            ]
            out.append(t("待补：{0}", join_list(items, lang=cur), lang=cur))
        elif part == "待补":
            out.append(t("待补", lang=cur))
        else:
            out.append(part)
    return t("；", lang=cur).join(out)


def summary_display(raw: str, lang=None) -> str:
    """纪要存的是中文标记「〔时间待核实〕」，给人看时换成当前语言。"""
    return raw.replace("〔时间待核实〕", t("〔时间待核实〕", lang=lang))


def show_paragraph_text(p: dict, lang=None) -> str:
    text = p.get("text", "")
    if p.get("unclear") and text == "（听不清，请听录音）":
        return t("（听不清，请听录音）", lang=lang)
    return text


def show_paragraph_zh(p: dict, lang=None) -> str:
    zh = p.get("zh", "")
    if p.get("unclear") and zh == "（听不清，请听录音）":
        return t("（听不清，请听录音）", lang=lang)
    if p.get("translation_failed") and zh == "（翻译失败）":
        return t("（翻译失败）", lang=lang)
    return zh
