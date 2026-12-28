"""会后本地分析。只在识别用的副本上处理回声，存档使用原始双声道。"""

import difflib
import re
from collections import Counter

import numpy as np

from . import text, trade
from .audio import SR


def reduce_echo(mic, reference):
    """每秒重新估计声学延迟。用多帧频谱估计线性回声，只减去与参考相关的分量。"""
    stride = SR
    radius = SR // 5
    out = mic.copy()
    evidence = []
    size = 512
    hop = size // 2
    win = np.hanning(size).astype(np.float32) ** 0.5
    for i in range(0, min(len(mic), len(reference) + radius), stride):
        end = min(len(mic), i + stride)
        start = max(0, i - radius)
        stop = min(end, len(reference))
        if stop - start < SR // 4:
            continue
        y, x = mic[start:stop], reference[start:stop]
        power = float(np.linalg.norm(x) * np.linalg.norm(y))
        if power < len(x) * 1e-6:
            continue
        n = 1 << (2 * len(x) - 1).bit_length()
        r = np.fft.irfft(np.fft.rfft(y, n) * np.fft.rfft(x, n).conj(), n)
        lag = int(np.argmax(np.abs(r[:radius])))
        peak = abs(float(r[lag])) / power
        if peak < 0.24:
            continue
        lo, hi = max(i, lag), min(end, len(reference) + lag)
        if hi - lo < size * 4:
            continue
        y, x = mic[lo:hi], reference[lo - lag : hi - lag]

        def frames(z):
            padded = np.pad(z, (hop, size))
            return np.fft.rfft(np.lib.stride_tricks.sliding_window_view(padded, size)[::hop] * win)

        X, Y = frames(x), frames(y)
        # 交叉估计，避免用同一帧拟合自己的语音。双人同时讲话时低相干频带保持原样。
        pred = np.zeros_like(Y)
        for parity in (0, 1):
            train = np.arange(len(X)) // 5 % 2 == parity
            a, b = X[train], Y[train]
            p = np.sum(abs(a) ** 2, axis=0) + 1e-7
            q = np.sum(abs(b) ** 2, axis=0) + 1e-7
            cross = np.sum(a.conj() * b, axis=0)
            coherence = abs(cross) ** 2 / (p * q)
            gain = np.clip((coherence - 0.25) / 0.40, 0, 1)
            pred[~train] = X[~train] * (cross / p * gain)
        blocks = np.fft.irfft(pred) * win
        estimate = np.zeros((len(blocks) + 1) * hop, dtype=np.float32)
        estimate[:-hop] += blocks[:, :hop].ravel()
        estimate[hop:] += blocks[:, hop:].ravel()
        residual = y - estimate[hop : hop + len(y)]
        if np.linalg.norm(residual) >= np.linalg.norm(y) * 0.98:
            continue
        edge = 48
        fade = np.linspace(0, 1, edge)
        residual[:edge] = fade * residual[:edge] + (1 - fade) * y[:edge]
        residual[-edge:] = fade * y[-edge:] + (1 - fade) * residual[-edge:]
        out[lo:hi] = residual
        evidence.append((lo / SR, hi / SR, lag / SR, peak))
    return out, evidence


def filter_speakers(mine, theirs, evidence):
    """仅在声学和文本都高度一致时去重，重叠发言有疑问则保留并标注。"""
    kept = []

    def norm(s):
        return re.sub(r"[^\w]", "", s.casefold())

    theirs = [t for t in theirs if not t.get("unclear")]
    for m in mine:
        if m.get("unclear"):
            kept.append(m)
            continue
        overlap = [t for t in theirs if min(t["end"], m["end"]) > max(t["start"], m["start"])]
        # ASR 常把同一句切成不同段。先拼接同一时段的对方文字，再找连续相同的词。
        duration = max(0.1, m["end"] - m["start"])
        coverage = sum(
            max(0, min(hi, m["end"]) - max(lo, m["start"]))
            for lo, hi, _, score in evidence
            if score >= 0.35
        )
        if overlap and coverage >= 0.55 * duration:
            tokens = m["text"].split()
            ref = " ".join(t["text"] for t in overlap).split()

            def key(w):
                return w.strip(".,;!?:¿¡()“”").casefold()

            aligned = difflib.SequenceMatcher(
                None, list(map(key, tokens)), list(map(key, ref)), autojunk=False
            )
            remove = set()
            for block in aligned.get_matching_blocks():
                if block.size >= 6 and len(" ".join(tokens[block.a : block.a + block.size])) >= 22:
                    remove.update(range(block.a, block.a + block.size))
            if remove:
                if len(remove) == len(tokens):
                    continue
                m = dict(
                    m,
                    uncertain=True,
                    mic_original=m["text"],
                    text=" ".join(w for i, w in enumerate(tokens) if i not in remove),
                )
        a = norm(m["text"])
        dup = False
        for t in overlap:
            start, end = max(t["start"], m["start"]), min(t["end"], m["end"])
            if end <= start:
                continue
            b = norm(t["text"])
            if min(len(a), len(b)) < 6:
                continue
            sim = difflib.SequenceMatcher(None, a, b, autojunk=False)
            match = sim.find_longest_match().size
            if match < 8 and sim.ratio() < 0.72:
                continue
            echo = any(lo < end and hi > start and score >= 0.35 for lo, hi, _, score in evidence)
            if (
                echo
                and not m.get("mic_original")
                and len(a) >= 12
                and a in b
                and numbers(m["text"]) == numbers(t["text"])
                and units(m["text"]) == units(t["text"])
                and abs(m["start"] - t["start"]) < 0.75
                and m["end"] <= t["end"] + 0.4
                and end - start >= 0.75 * (m["end"] - m["start"])
            ):
                dup = True
                break
            if match >= 0.55 * min(len(a), len(b)) or sim.ratio() >= 0.65:
                m["uncertain"] = True
        if not dup:
            kept.append(m)
    return kept


NUMBER = re.compile(r"\d+(?:[.,]\d+)*")
STAMP = re.compile(r"\[(\d{1,3}:\d{2}(?::\d{2})?)\]")


def numbers(text):
    return Counter(n.replace(",", ".") for n in NUMBER.findall(text))


UNIT = {
    "USD": r"US\$|\bUSD\b|美元|美金",
    "BRL": r"(?<![a-z])R\$|\bBRL\b|雷亚尔|巴币|巴西币|\breais\b",
    "kg": r"(?<![a-z])kg(?![a-z])|公斤|千克|\bquilos?\b",
    "mg": r"(?<![a-z])mg(?![a-z])|毫克",
    "g": r"(?<![a-z])g(?![a-z])|(?<!千)(?<!毫)克|\bgramas?\b",
    "t": r"(?<![a-z])t(?![a-z])|吨|\btoneladas?\b",
    "%": r"%|％|百分之|\bpor cento\b",
    "ppm": r"ppm",
    "FTU": r"FTU",
}


def units(text):
    return {key for key, pattern in UNIT.items() if re.search(pattern, text, re.I)}


# 本机翻译容易译错、光对数字看不出来的说法：「de entrada」译成「入场」，「centavos」译成「美分」。
# 原文里有、译文里却找不到对应的说法时提醒核对。只用在本机翻出来的句子上
MONEY = re.compile(
    r"\d|%|\b(?:por c(?:i)?ento|percent|mil|reais|real|d[óo]lar(?:es)?|dollars?|euros?|pesos?|pagamento|pago|pagar|"
    r"payment|parcelas?|cuotas?|saldo|restante|vezes|juros|inter[eé]s|vista|contado|pedido)\b|R\$",
    re.I,
)
# 每项：提醒语、原文里的说法、译文里认可的说法、要不要同一句里提到钱
TERMS = [
    (
        "付款条件待核实",  # 首付、定金
        r"\b(?:de|como|uma|sem|na|a|dar de|damos de) entrada\b|\bentrada (?:de\b|\+)|\benganche\b|"
        r"\banticipo\b|\badiantamento\b|\bsinal de\b|\bdown ?payments?\b|\bup-?front\b|\bdeposit\b",
        r"首付|头款|头期|定金|订金|预付|首期|首款|先付|先支付|预先支付|预支付|保证金|押金|首笔|前期款|"
        r"down ?payment|deposit|up-?front|advance|initial payment|prepay|anticip|enganche|entrada|dep[óo]sito|"
        r"adelant|se[ñn]al|sinal|adiantamento|inicial",
        True,
    ),
    (
        "付款条件待核实",  # 分期
        r"\bparcelas?\b|\bparcelad[oa]s?\b|\bpresta(?:ção|ções)\b|\bcuotas?\b|\bmensualidades\b|"
        r"\binstall?ments?\b|\b(?:em|en) (?:\d+|duas|dos|três|tres|quatro|cuatro|cinco|seis) (?:vezes|pagos|plazos)\b|"
        r"\ba plazos\b",
        r"分期|期付|[\d一二两三四五六七八九十]\s*[期笔]|次付|分[^。，]{0,4}[次笔期]|月供|按月|期款|"
        r"instal?lments?|payments?|monthly|cuotas?|plazos?|pagos?|parcel|prestaç|vezes|mensa",
        True,
    ),
    (
        "付款条件待核实",  # 现款、一次付清
        r"\bà vista\b|\b(?:al|de) contado\b|\bin cash\b|\bcash (?:payment|in advance|up front)\b|\bpay(?:ment)? in full\b",
        r"现金|现付|现款|现结|一次性|全款|即期|即付|当场|立即支付|付清|全额|见单|见票|"
        r"cash|in full|lump sum|at sight|up-?front|immediate|efectivo|contado|[àa] (?:la )?vista",
        True,
    ),
    (
        "付款条件待核实",  # 免息
        r"\bsem juros\b|\bsin inter[eé]s(?:es)?\b|\binterest[- ]free\b|\b(?:no|without) interest\b",
        r"免息|无息|零利息|(?:不|没有|无需?|免)[^。，]{0,4}利息|不计息|"
        r"interest[- ]free|(?:no|without)(?: \w+)? interest|sin inter[eé]s|sem juros",
        False,
    ),
    (
        "付款条件待核实",  # 尾款
        r"\b(?:o saldo|o restante|el saldo|el resto|el restante|the (?:remaining )?balance|the remainder)\b",
        r"尾款|余款|余额|剩余|其余|剩下|尾数|balance|remain|rest|saldo|restante|resto",
        True,
    ),
    (
        "折扣待核实",
        r"\b(?:descontos?|descuentos?|discounts?|rebajas?|abatimento)\b",
        r"折|优惠|减|降价|让利|discount|\boff\b|rebate|reduction|descuento|desconto|rebaja|abatimento",
        False,
    ),
]


def doubtful_terms(source, target):
    found = []
    for label, said, accepted, needs_money in TERMS:
        if (
            label not in found
            and re.search(said, source, re.I)
            and not re.search(accepted, target, re.I)
        ):
            if not needs_money or MONEY.search(source):
                found.append(label)
    # 雷亚尔、欧元的「分」不是美分
    if (
        re.search(r"\b(?:centavos?|c[eé]ntimos?)\b", source, re.I)
        and not re.search(r"d[óo]lar|USD|US\$", source, re.I)
        and re.search(r"美分|美元|美金|\bUSD\b|US\$|\bdollars?\b|d[óo]lar", target, re.I)
    ):
        found.append("金额待核实")
    return found


def warnings(p, source_lang="", target_lang=""):
    notes = []
    if p.get("uncertain"):
        notes.append("说话人待核实")
    if p.get("translation_failed"):
        notes.append("翻译待补")
    elif p.get("zh"):
        notes.extend(trade.differences(p["text"], p["zh"], source_lang, target_lang))
        if p.get("mt") and p["zh"] != p["text"]:  # 免费路线的机器翻译，哪一种都要核对
            notes.extend(doubtful_terms(p["text"], p["zh"]))
    return "、".join(notes)


def box(text):
    """给人看时，把待办的「[ ] 」换成方框符号。"""
    return re.sub(r"^\[([ xX])\]\s+", lambda m: "☐ " if m[1] == " " else "☑ ", text)


def validate_summary(summary, stamps):
    # 仅将全文中实际存在的时间设为可点击，不猜时间。
    lines = []
    for raw in summary.splitlines():
        s = STAMP.sub(lambda m: m[0] if m[1] in stamps else "〔时间待核实〕", raw.strip())
        if s and not s.startswith("#") and not STAMP.search(s) and "时间待核实" not in s:
            s += " 〔时间待核实〕"
        lines.append(s)
    return "\n".join(lines)


def fmt_time(sec):
    sec = int(sec)
    h, m, s = sec // 3600, sec // 60 % 60, sec % 60
    return f"{h}:{m:02d}:{s:02d}" if h else f"{m:02d}:{s:02d}"


def paragraphs(segs, max_gap=1.5, max_chars=450):
    segs = sorted(segs, key=lambda s: s["start"])
    out = []
    for s in segs:
        last = out[-1] if out else None
        if s.get("unclear") or (last and last.get("unclear")):  # 「听不清」单独成段，不跟真话混在一起
            if (
                last
                and last.get("unclear")
                and s.get("unclear")
                and last["speaker"] == s["speaker"]
                and s["start"] - last["end"] <= 10
            ):
                last["end"] = max(last["end"], s["end"])
            else:
                out.append(dict(s))
        elif (
            last
            and not last.get("mic_original")
            and not s.get("mic_original")
            and last["speaker"] == s["speaker"]
            and last.get("uncertain") == s.get("uncertain")
            and s["start"] - last["end"] <= max_gap
            and len(last["text"]) + len(s["text"]) <= max_chars
        ):
            last["text"] = text.join(last["text"], s["text"])
            last["end"] = max(last["end"], s["end"])
        else:
            out.append(dict(s))
    return out
