"""对照双语原句中的日期、数值与单位。只标记差异，不改写报价。"""

import re
from collections import Counter
from decimal import Decimal

DATE = re.compile(r"(?<!\d)(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?(?!\d)")
MONTHS = {
    month: n
    for calendar in (
        "janeiro fevereiro março abril maio junho julho agosto setembro outubro novembro dezembro",
        "enero febrero marzo abril mayo junio julio agosto septiembre octubre noviembre diciembre",
        "january february march april may june july august september october november december",
    )
    for n, month in enumerate(calendar.split(), 1)
}
MONTH = "|".join(MONTHS)
NAMED_DATE = re.compile(
    rf"(?<!\d)(?:(\d{{1,2}})\s+(?:de\s+)?({MONTH})\b|\b({MONTH})\s+(\d{{1,2}})(?:st|nd|rd|th)?\b)"
    r"(?:,?\s+(?:de\s+)?(\d{4})\b)?",
    re.I,
)
SHORT_DATE = re.compile(r"(?<!\d)(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]")
AMOUNT = re.compile(r"\d+(?:[.,]\d+)*")
LABELS = {
    "USD": r"US\$|(?<![A-Za-z])\$|USD|dollars?|美元|美金",
    "BRL": r"R\$|BRL|reais|real|雷亚尔|巴西币|巴币",
    "EUR": r"€|EUR|euros?|欧元",
    "CNY": r"CNY|RMB|人民币|元人民币|元|￥",
    "GBP": r"£|GBP|英镑",
    "t": r"t|tons?|tonnes?|toneladas?|吨",
    "kg": r"kg|kilograms?|quilos?|kilos?|公斤|千克",
    "mg": r"mg|毫克",
    "g": r"g|grams?|gramas?|克",
    "box": r"boxes|box|caixas?|cajas?|cartons?|箱",
    "piece": r"pieces?|pcs|units?|unidades?|件",
    "%": r"%|％|percent|por cento|por ciento|百分之",
    "ppm": r"ppm",
    "FTU": r"ftu",
}
UNITS = {name: re.compile("(?:" + value + ")(?![a-z])", re.I) for name, value in LABELS.items()}
PREFIX = re.compile(r"(US\$|R\$|USD|BRL|EUR|CNY|RMB|GBP|€|￥|£|人民币|百分之|(?<![A-Za-z])\$)\s*$", re.I)
SCALE = {"t": 1000000, "kg": 1000, "g": 1, "mg": "0.001"}


# 只收各语言独有的常见小词，用来认出一句话说的是哪种语言
WORDS = {
    lang: re.compile(rf"\b(?:{words})\b", re.I)
    for lang, words in {
        "en": "the|is|are|was|we|you|and|of|to|for|with|will|our|this|that|it|per|dollars",
        "pt": "o|os|é|uma|não|com|em|são|você|da|dos|das|e|na|ao|preço|reais",
        "es": "el|la|los|las|es|una|y|en|con|del|son|usted|precio",
    }.items()
}
CJK = re.compile(r"[\u3040-\u30ff\u3400-\u9fff\uac00-\ud7af]")
COMMA_DECIMAL = {"pt", "de", "it", "nl", "fr", "pl", "ru", "tr", "id", "vi"}


def _reading(lang):
    """「48.500」这种写法怎么读。西班牙语各国习惯不同，两种都算对。"""
    if lang == "es":
        return ("pt", "en")
    return ("pt",) if lang in COMMA_DECIMAL else ("en",)


def _modes(lang, text):
    """会议语言之外，也看这一句本身：葡语会议里常有人用英语报价。没给语言时按原有规则。"""
    base = re.split(r"[-_]", (lang or "").strip().lower())[0]
    if not base:
        return ("",)
    hits = {name: len(pattern.findall(text)) for name, pattern in WORDS.items()}
    heard = max(hits, key=hits.get)
    if hits[heard] <= hits.get(base, 0):
        heard = ""
    if CJK.search(text):
        heard = "zh"
    modes = [m for name in (base, heard) if name not in ("", "auto") for m in _reading(name)]
    return tuple(dict.fromkeys(modes)) or ("pt", "en")


def number(raw, unit, label, mode=""):
    # 同时出现两个分隔符时，最后一处是小数点。单个三位尾数按语言或原有规则判断是不是千位。
    if "," in raw and "." in raw:
        group = "." if raw.rfind(",") > raw.rfind(".") else ","
        raw = raw.replace(group, "")
    elif re.fullmatch(r"[1-9]\d{0,2}(?:[.,]\d{3})+", raw):
        if raw.count(",") + raw.count(".") > 1:
            raw = raw.replace(",", "").replace(".", "")
        elif mode == "en":
            if "," in raw:
                raw = raw.replace(",", "")
        elif mode == "pt":
            if "." in raw:
                raw = raw.replace(".", "")
        elif (unit == "BRL" and "." in raw) or (
            "," in raw and (unit in ("USD", "CNY") or re.match(r"[一-鿿]", label))
        ):
            raw = raw.replace(",", "").replace(".", "")
    decimal = raw.replace(",", ".")
    if decimal.count(".") > 1 or len(decimal) > 24:
        return raw
    return Decimal(decimal)


def facts(text, mode=""):
    values = Counter()
    for match in DATE.finditer(text):
        values[("date", tuple(map(int, match.groups())))] += 1
    text = DATE.sub(" ", text)
    for d, m, m2, d2, year in NAMED_DATE.findall(text):
        values[("date", (int(year or 0), MONTHS[(m or m2).lower()], int(d or d2)))] += 1
    text = NAMED_DATE.sub(" ", text)
    for month, day in SHORT_DATE.findall(text):
        values[("date", (0, int(month), int(day)))] += 1
    text = SHORT_DATE.sub(" ", text)
    for match in AMOUNT.finditer(text):
        prefix = PREFIX.search(text[max(0, match.start() - 14) : match.start()])
        label = prefix[1] if prefix else text[match.end() : match.end() + 22].lstrip()
        unit = next((k for k, r in UNITS.items() if r.match(label)), "")
        value = number(match[0], unit, label, mode)
        if unit in SCALE and isinstance(value, Decimal):
            value *= Decimal(SCALE[unit])
            unit = "g"
        values[(unit, value)] += 1
    return values


ROLES = {
    "freight": r"运费|运输费|\b(?:frete|freight|shipping|flete)\b",
    "total": r"总额|总价|合计|\btotal\b",
    "sample": r"样品|样本|\b(?:samples?|amostras?|muestras?)\b",
    "order": r"订单|订货|\b(?:orders?|pedidos?)\b",
    "deposit": r"预付|[定订]金|\b(?:deposit|entrada|anticipo)\b",
    "balance": r"尾款|余款|\b(?:balance|restante|saldo)\b",
}


def by_role(text, mode=""):
    """分句中只有一个明确的项目和一个数值时，才把它们配在一起。"""
    result = {}
    for part in re.split(r"[。！？；，;!?\n]|[.,](?!\d)", text):
        if not AMOUNT.search(part):
            continue
        keys = [key for key, pattern in ROLES.items() if re.search(pattern, part, re.I)]
        if len(keys) == 1 and (values := facts(part, mode)).total() == 1:
            result.setdefault(keys[0], Counter()).update(values)
    return result


def _compare(source, target, source_mode, target_mode):
    a, b = facts(source, source_mode), facts(target, target_mode)

    def values(items):
        return Counter(v for _, v in items.elements())

    notes = []
    left, right = values(a), values(b)
    if left != right:
        notes.append("数字待核实")
    units_a = Counter(k for k, _ in a.elements() if k and k != "date")
    units_b = Counter(k for k, _ in b.elements() if k and k != "date")
    if units_a != units_b or (a != b and left == right) or rates(source) != rates(target):
        notes.append("单位或币种待核实")
    if not notes and a.total() > 1:
        src, dst = by_role(source, source_mode), by_role(target, target_mode)
        common = src.keys() & dst.keys()
        if len(common) >= 2 and any(src[key] != dst[key] for key in common):
            notes.append("数字对应项目待核实")
    return notes


def differences(source, target, source_lang="", target_lang=""):
    if source == target:
        return []
    pairs = [(s, t) for s in _modes(source_lang, source) for t in _modes(target_lang, target)]
    if CJK.search(source + target):
        pairs.insert(0, ("", ""))  # 有一边是中文时，原有规则认可的照样认可
    best = None
    for source_mode, target_mode in pairs:
        notes = _compare(source, target, source_mode, target_mode)
        if not notes:
            return []
        if best is None or len(notes) < len(best):
            best = notes
    return best


def rates(text):
    """每公斤与每吨不能因单价相同而被当作同一报价。"""
    rates = set()
    for marker in re.finditer(r"(?:/|\bper\s+|\bpor\s+|每)\s*", text, re.I):
        tail = text[marker.end() :]
        for name, unit in UNITS.items():
            if name in SCALE and unit.match(tail):
                rates.add(name)
    return rates
