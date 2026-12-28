"""本地模型定位、噪声过滤和 Whisper 识别。"""

import difflib
import importlib.util
import re
from pathlib import Path

import numpy as np

from .config import UserFileNotFoundError, data_path
from .i18n import t


def installed():
    """本机识别是可选组件，没装时只用云端。"""
    return importlib.util.find_spec("mlx_whisper") is not None


def model_path(cfg, *, download=False):
    """只有安装时允许下载模型。正常运行时只使用指定目录或本地缓存。"""
    name = cfg["whisper_model"]
    if name.startswith(("/", "~", ".")):
        folder = data_path(name)
    else:
        from huggingface_hub import snapshot_download

        folder = Path(
            snapshot_download(
                repo_id=name,
                cache_dir=str(data_path(cfg["model_cache"])),
                token=False,
                local_files_only=not download,
            )
        )
    if not (folder / "config.json").is_file() or not any(
        (folder / f).is_file() for f in ("weights.safetensors", "weights.npz")
    ):
        raise UserFileNotFoundError(t("未找到完整的 Whisper 模型，请检查 whisper_model 和 model_cache"))
    return str(folder)


# 杂音里常编出来的视频片尾话。整句就是这么一句才算，真话里提到字幕、网址照常留下
_CREDIT = re.compile(
    r"""\W*(?:
    (?:legendas?|subt[ií]tulos|subtitles|captions)\W+(?:\w+\W+){0,8}amara\.org(?:\ community)?
    |(?:www\.)?amara\.org
    |legendas?\s+(?-i:[A-ZÀ-Ö][a-zà-ö]+\ [A-ZÀ-Ö][a-zà-ö]+)
    |a\ cidade\ no\ brasil
    |inscreva-se(?:\ no\ (?:nosso\ )?canal)?
    |obrigad[oa]\ por\ assistir(?:\ (?:a[o]?\ )?(?:o\ )?v[ií]deo)?
    |thanks?(?:\ you)?\ (?:so\ much\ )?for\ watching(?:\ (?:this|the)\ video)?
    |(?:中文)?字幕(?:志愿者.{0,12}|(?:由|by|:|：)?\s*amara\.org\s*(?:社区|社群)?\s*(?:提供|制作)?)?
    )?\W*""",
    re.I | re.X,
)
# 只有一个网址或一句署名，分不清是编的还是真说了，标成听不清
_DOUBTFUL = re.compile(
    r"""\W*(?:
    (?:https?://)?(?:[\w-]+\.)+(?:com|org|net|tv|br|cn|io)(?:/\S*)?
    |(?:legendas?|subt[ií]tulos|subtitles|captions)\s+(?:pel[ao]|por|by)(?-i:(?:\s+[A-ZÀ-Ö][\w-]+){2,3})
    |字幕\s*(?:由|by|:|：).{0,20}(?:社区|社群|字幕组)\s*(?:提供|制作)?
    )\W*""",
    re.I | re.X,
)


def is_hallucination(seg):
    text = seg["text"].strip()
    if _CREDIT.fullmatch(text):
        return True
    if seg.get("compression_ratio", 0) > 2.6:  # 一句话反复重复
        return True
    if seg.get("no_speech_prob", 0) > 0.6 and seg.get("avg_logprob", 0) < -0.8:
        return True
    if (
        re.fullmatch(r"(e aí|obrigad[oa]|tchau)[.!?]*", text, re.I)
        and seg.get("no_speech_prob", 0) > 0.3
    ):
        return True
    return False


def is_doubtful(text):
    return bool(_DOUBTFUL.fullmatch(text.strip()))


UNCLEAR = "（听不清，请听录音）"
# whisper 在杂音上最爱编的几句短话。真有人说时把握通常高得多，所以还要看把握
_STOCK_RE = re.compile(
    r"\W*(wow|thank you( very much| so much)?|thanks|bye([- ]bye)?|you|e aí|obrigad[oa]|tchau)\W*", re.I
)


def _echoes_prompt(text, prompt):
    """把提示里的专业词表照抄出来，不是真听到的。"""
    a, b = (re.findall(r"\w+", t.lower()) for t in (text, prompt))
    if len(a) < 3:
        return False
    m = difflib.SequenceMatcher(None, a, b, autojunk=False).find_longest_match(0, len(a), 0, len(b))
    return m.size >= max(3, 0.7 * len(a))


def judge(seg, prompt=""):
    """whisper 认出的一句能不能信：keep 留下，drop 是编的、扔掉，unclear 是有人说话但没认清。

    看 avg_logprob（整句的把握）。turbo 模型的 no_speech_prob 几乎总是 0，靠它判断不了有没有人说话。
    短句阈值更严格。改变阈值时需同时评估误删率和噪声误识别率。
    """
    if is_hallucination(seg):
        return "drop"
    text, sure = seg["text"].strip(), seg.get("avg_logprob", 0)
    if len(re.findall(r"\w+", text)) <= 3 and (
        sure < -0.8 or (sure < -0.45 and _STOCK_RE.fullmatch(text))
    ):
        return "drop"
    if sure < -0.6 and _echoes_prompt(text, prompt):
        return "drop"
    return "unclear" if sure < -1.0 or is_doubtful(text) else "keep"


def _same_words(a, b):
    a, b = (" ".join(re.findall(r"\w+", t.lower())) for t in (a, b))
    return difflib.SequenceMatcher(None, a, b, autojunk=False).ratio() >= 0.6


def prompt(vocab, previous):
    """词表加上一句话。都没有就不给提示：只给一个句号，whisper 会吐出多余的标点和重复的字。"""
    vocab = vocab.strip().rstrip(".。")
    return " ".join(filter(None, [vocab and vocab + ".", previous[-150:].strip()]))


def whisper(audio, language, prompt="", fast=False, dropped=None, *, model):
    """返回 [{'start','end','text'}]（秒，相对这段音频的开头）。

    没认清的长句不照抄（那多半是乱编的），换成 UNCLEAR 并带 unclear=True，连着的几句合成一条。
    整段只认出几个词时，不给提示再认一遍，两次对不上就不要：提示里带着上一句话，
    遇到杂音 whisper 会照着重复（「Wow. Wow. Wow.」），把握还显得很高。真话两次基本一样。
    dropped 传一个列表进来，会记下被扔掉的时间段。
    """
    import mlx_whisper

    lang = None if language in (None, "", "auto") else language
    kw = dict(
        path_or_hf_repo=model,
        language=lang,
        condition_on_previous_text=False,
        initial_prompt=prompt or None,
        verbose=None,
    )
    if fast:
        kw["temperature"] = 0.0
    r = mlx_whisper.transcribe(audio.astype(np.float32), **kw)
    out = []
    for s in r.get("segments", []):
        t = s["text"].strip()
        if not t:
            continue
        start, end, verdict = float(s["start"]), float(s["end"]), judge(s, prompt)
        if verdict == "drop":
            if dropped is not None:
                dropped.append((start, end))
        elif verdict == "keep":
            out.append({"start": start, "end": end, "text": t})
        elif out and out[-1].get("unclear"):
            out[-1]["end"] = max(out[-1]["end"], end)
        else:
            out.append({"start": start, "end": end, "text": UNCLEAR, "unclear": True})
    text = " ".join(p["text"] for p in out)
    if (
        prompt
        and not fast
        and out
        and not any(p.get("unclear") for p in out)
        and len(re.findall(r"\w+", text)) <= 4
    ):
        again = mlx_whisper.transcribe(
            audio.astype(np.float32), **{**kw, "initial_prompt": None, "temperature": 0.0}
        )
        if not _same_words(text, " ".join(s["text"] for s in again.get("segments", []))):
            if dropped is not None:
                dropped.extend((p["start"], p["end"]) for p in out)
            return []
    return out
