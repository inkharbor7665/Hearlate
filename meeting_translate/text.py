"""把识别出的词拼成句子。中文、日文、泰文的词之间不加空格。"""

import re

from .local import UNCLEAR, is_doubtful, is_hallucination

_NO_SPACE_BEFORE = set(",.;:!?…%)]}»”’。，、；：！？）")


# 韩文的词之间要加空格，所以不在内
_UNSPACED = re.compile(r"[\u0e00-\u0e7f\u3000-\u30ff\u3400-\u9fff\uff00-\uffef]")


def join(left, right):
    left, right = left.rstrip(), right.strip()
    if not left or not right:
        return left or right
    tight = right[0] in _NO_SPACE_BEFORE or (_UNSPACED.match(right) and _UNSPACED.match(left[-1]))
    return left + right if tight else f"{left} {right}"


def starts_alone(char):
    """中文、日文、泰文的字自己就是一个词，标点除外。"""
    return bool(_UNSPACED.match(char)) and char not in _NO_SPACE_BEFORE


def join_words(words):
    out = ""
    for w in words:
        out = join(out, w["text"])
    return out


def _ends_sentence(t):
    t = t.rstrip("\"'”’)")
    return t.endswith((".", "?", "!", "。", "？", "！")) and not t.endswith(("...", "…"))


def words_to_segments(words, max_gap=1.0, max_len=25.0, dropped=None):
    """把逐词结果拼成一句一段：句号、问号处断开；停顿超过 1 秒、一段超过 25 秒、换人说话也断开。

    dropped 传一个列表进来，会记下被当成片尾话扔掉的时间段。
    """
    segs, cur = [], []
    for w in words:
        if cur and (
            w["start"] - cur[-1]["end"] > max_gap
            or w["end"] - cur[0]["start"] > max_len
            or w.get("who") != cur[-1].get("who")
        ):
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
        if not text:
            continue
        start, end = s[0]["start"], max(s[-1]["end"], s[0]["start"] + 0.1)
        if is_hallucination({"text": text}):
            if dropped is not None:
                dropped.append((start, end))
            continue
        item = {"start": start, "end": end, "text": text}
        if is_doubtful(text):
            item.update(text=UNCLEAR, unclear=True)
        if s[0].get("who") is not None:
            item["who"] = s[0]["who"]
        out.append(item)
    return out
