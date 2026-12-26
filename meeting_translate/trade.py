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
    "USD": r"US\$|USD|dollars?|美元|美金",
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
PREFIX = re.compile(r"(US\$|R\$|USD|BRL|EUR|CNY|RMB|GBP|€|￥|£|人民币|百分之)\s*$", re.I)
SCALE = {"t": 1000000, "kg": 1000, "g": 1, "mg": "0.001"}


def number(raw, unit, label):
    # 同时出现两个分隔符时，最后一处是小数点。单个三位尾数只在有依据时按千位处理。
    if "," in raw and "." in raw:
        group = "." if raw.rfind(",") > raw.rfind(".") else ","
        raw = raw.replace(group, "")
    elif re.fullmatch(r"[1-9]\d{0,2}(?:[.,]\d{3})+", raw):
        if (
            raw.count(",") + raw.count(".") > 1
            or (unit == "BRL" and "." in raw)
            or ("," in raw and (unit in ("USD", "CNY") or re.match(r"[一-鿿]", label)))
        ):
            raw = raw.replace(",", "").replace(".", "")
    decimal = raw.replace(",", ".")
    if decimal.count(".") > 1 or len(decimal) > 24:
        return raw
    return Decimal(decimal)


def facts(text):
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
        value = number(match[0], unit, label)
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


def by_role(text):
    """分句中只有一个明确的项目和一个数值时，才把它们配在一起。"""
    result = {}
    for part in re.split(r"[。！？；，;!?\n]|[.,](?!\d)", text):
        if not AMOUNT.search(part):
            continue
        keys = [key for key, pattern in ROLES.items() if re.search(pattern, part, re.I)]
        if len(keys) == 1 and (values := facts(part)).total() == 1:
            result.setdefault(keys[0], Counter()).update(values)
    return result


def differences(source, target):
    if source == target:
        return []
    a, b = facts(source), facts(target)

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
        src, dst = by_role(source), by_role(target)
        common = src.keys() & dst.keys()
        if len(common) >= 2 and any(src[key] != dst[key] for key in common):
            notes.append("数字对应项目待核实")
    return notes


def rates(text):
    """每公斤与每吨不能因单价相同而被当作同一报价。"""
    rates = set()
    for marker in re.finditer(r"(?:/|\bper\s+|\bpor\s+|每)\s*", text, re.I):
        tail = text[marker.end() :]
        for name, unit in UNITS.items():
            if name in SCALE and unit.match(tail):
                rates.add(name)
    return rates
