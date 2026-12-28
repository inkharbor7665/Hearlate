"""对照双语原句中的日期、数值与单位。只标记差异，不改写报价。

windows/review/trade.js 是同一套规则，两边要一起改，共用 tests/quote_pairs.json。
"""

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
    "USD": r"US\$|(?<![A-Za-z])\$|USD|dollars?|d[óo]lar(?:es)?|美元|美金",
    "BRL": r"R\$|BRL|reais|real|雷亚尔|巴西币|巴币",
    "EUR": r"€|EUR|euros?|欧元",
    "CNY": r"CNY|RMB|yuan|人民币|元人民币|元|￥",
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


def _numbering(*groups):
    return {
        word: start + i * step
        for start, step, names in groups
        for i, same in enumerate(names.split())
        for word in same.split("/")
    }


# 会上报数常用的英语、葡语、西语数词。斜线隔开的是同一个数的不同写法
SPOKEN = _numbering(
    (1, 1, "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen"),
    (16, 1, "sixteen seventeen eighteen nineteen"),
    (20, 10, "twenty thirty forty fifty sixty seventy eighty ninety"),
    (
        1,
        1,
        "um/uma dois/duas três quatro cinco seis sete oito nove dez onze doze treze catorze/quatorze",
    ),
    (15, 1, "quinze dezesseis/dezasseis dezessete/dezassete dezoito dezenove/dezanove"),
    (20, 10, "vinte trinta quarenta cinquenta sessenta setenta oitenta noventa cem/cento"),
    (200, 100, "duzentos/duzentas trezentos/trezentas quatrocentos/quatrocentas quinhentos/quinhentas"),
    (
        600,
        100,
        "seiscentos/seiscentas setecentos/setecentas oitocentos/oitocentas novecentos/novecentas",
    ),
    (1, 1, "un/uno/una dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince"),
    (16, 1, "dieciséis diecisiete dieciocho diecinueve veinte veintiuno/veintiún/veintiuna veintidós"),
    (23, 1, "veintitrés veinticuatro veinticinco veintiséis veintisiete veintiocho veintinueve"),
    (30, 10, "treinta cuarenta cincuenta sesenta setenta ochenta noventa cien/ciento"),
    (200, 100, "doscientos/doscientas trescientos/trescientas cuatrocientos/cuatrocientas"),
    (500, 100, "quinientos/quinientas seiscientos/seiscientas setecientos/setecientas"),
    (800, 100, "ochocientos/ochocientas novecientos/novecientas"),
)
ORDINALS = _numbering(
    (1, 1, "first second third fourth fifth sixth seventh eighth ninth tenth eleventh twelfth"),
    (1, 1, "primeiro/primeira segundo/segunda terceiro/terceira quarto/quarta quinto/quinta"),
    (1, 1, "primer/primero/primera segundo/segunda tercer/tercero/tercera cuarto/cuarta quinto/quinta"),
)
BIG = {
    **dict.fromkeys("thousand mil".split(), 1000),
    **dict.fromkeys("million millions milhão milhões millón millones".split(), 10**6),
    **dict.fromkeys("billion billions bilhão bilhões".split(), 10**9),
}
DOZEN = dict.fromkeys("dozen dúzia dúzias docena docenas".split(), 12)
SHORT = {"k": 1000, "K": 1000, "M": 10**6, "MM": 10**6, "mn": 10**6, "bn": 10**9}
HAN_BIG = {"百": 100, "千": 1000, "万": 10**4, "萬": 10**4, "百万": 10**6, "千万": 10**7}
HAN_BIG |= {"亿": 10**8, "億": 10**8}


def _any(words):
    return "|".join(sorted(words, key=lambda w: (-len(w), w)))


_HALF = r"\s+(?:and\s+a\s+half|e\s+mei[oa]|y\s+medi[oa])\b"
_WORD = f"(?:{_any([*SPOKEN, *BIG, *DOZEN, 'hundred'])})"
IN_WORDS = re.compile(
    rf"\b{_WORD}\b(?:(?:{_HALF}|\s+(?:and|e|y)(?=\s)|[\s-])\s*{_WORD}\b)*(?:{_HALF})?", re.I
)
IN_BIG = re.compile(
    rf"({AMOUNT.pattern})\s*(mil\s+(?:milhões|millones)|{_any(BIG)})\b({_HALF})?"
    r"(?:\s+(?:[ey]\s+)?(\d{3})(?![\d.,]*\d|\s*(?:mil|k)))?",
    re.I,
)
IN_SHORT = re.compile(rf"({AMOUNT.pattern})(\s?[kK]|MM?|mn|bn)(?![A-Za-z])")
# 千瓦、千米这些是单位，不是一千
IN_HAN_BIG = re.compile(rf"({AMOUNT.pattern})\s*(百万|千万|[万萬亿億]|[百千](?![分克瓦米卡伏赫焦帕字]))")
IN_HAN = re.compile(
    r"[一二两兩三四五六七八九十](?:[零〇一二两兩三四五六七八九十百万萬亿億]|千(?![克瓦米卡伏赫焦帕字]))*"
    r"(?:[点點][零〇一二三四五六七八九]+[万萬亿億]?)?"
)
HAN = {c: i for i, c in enumerate("零一二三四五六七八九")} | {"〇": 0, "两": 2, "兩": 2}
HAN_DATE = re.compile(r"([一二三四五六七八九十]{1,2})月([一二三四五六七八九十]{1,3})[日号]")
# 打九五折是减 5%，打八折是减 20%
OFF = re.compile(r"(\d+(?:\.\d+)?|[一二三四五六七八九]+|对|對)\s*折(?![扣叠疊页頁])")
TENTHS = re.compile(
    r"(\d+(?:\.\d+)?|[一二两兩三四五六七八九])\s*成(?![本为為立功熟交员員果都不品长長分])"
)
# one point two million
ZERO_TO_NINE = {"zero": 0, "oh": 0, **{w: n for w, n in SPOKEN.items() if n < 10}}
POINT = re.compile(
    rf"\b({_any(SPOKEN)})\s+(?:point|ponto|punto|vírgula|coma)\s+((?:{_any(ZERO_TO_NINE)})\b"
    rf"(?:\s+(?:{_any(ZERO_TO_NINE)})\b)*)",
    re.I,
)
OF_PRICE = re.compile(
    r"(\d+(?:[.,]\d+)?)\s*(?:%|％)\s*(?:of|do|del)\s+(?:the\s+|our\s+)?(?:\w+\s+)?(?:price|preço|precio)\b",
    re.I,
)
HALF_PRICE = re.compile(
    r"\bhalf(?:\s+the)?\s+price\b|\bhalf\s+off\b|\bmetade\s+do\s+preço\b|\bmitad\s+de(?:l|\s+su)?\s+precio\b"
    r"|半价|半價|价格的一半|一半的?价格",
    re.I,
)
WEEKS = re.compile(r"\s*(?:weeks?\b|semanas?\b|周(?!年)|週(?!年)|个?星期|个?礼拜)", re.I)
DAYS = re.compile(r"(?:\bdays?|\bd[ií]as?)\b|天", re.I)
NEXT_MONTH = re.compile(rf"\s*(?:de\s+)?(?:{MONTH})\b", re.I)


def _plain(value):
    return format(Decimal(value).normalize(), "f")


def _place(n):
    """一个数词最低的有效位：四十后面还能接个位，十五后面不能再接。"""
    if n < 20:
        return 1
    return 100 if n % 100 == 0 else 10 if n % 10 == 0 else 1


def _spoken(phrase):
    """「forty-eight thousand five hundred」是一个数，「five and ten」是两个。返回各数和用了几个词。"""
    out = []
    total = part = Decimal(0)
    size = count = last = 0

    def close():
        nonlocal total, part, size, count, last
        if count:
            out.append((total + part, count))
        total = part = Decimal(0)
        size = count = last = 0

    phrase = re.sub(_HALF, " half", phrase.lower())
    for word in re.split(r"[\s-]+", phrase):
        if word in ("and", "e", "y", ""):
            continue
        if word == "half":
            if last in BIG.values():
                total += Decimal(last) / 2
            else:
                part += Decimal("0.5")
            continue
        if word == "hundred":
            if part >= 100:
                close()
            part, last = (part or 1) * 100, 100
        elif word in DOZEN:
            part, last = (part or 1) * 12, 1
        elif scale := BIG.get(word):
            if size and scale > size:  # mil millones 是十亿
                total = (total + part) * scale
            elif size == scale:  # mil y dos mil 是两个数
                following, part = part or 1, Decimal(0)
                close()
                total = Decimal(following * scale)
            else:
                total += (part or 1) * scale
            part, size, last = Decimal(0), scale, scale
        else:
            n = SPOKEN[word]
            if count and not n < last:
                close()
            part, last = part + n, _place(n)
        count += 1
    close()
    if len(out) == 2 and out[0][0] in (19, 20) and 10 <= out[1][0] < 100:  # twenty twenty-seven
        return [(out[0][0] * 100 + out[1][0], 4)]
    return out


def _han(text):
    whole, _, tail = re.sub("點", "点", text).partition("点")
    scale = 1
    if tail and tail[-1] in HAN_BIG:
        scale, tail = HAN_BIG[tail[-1]], tail[:-1]
    if not re.search("[十百千万萬亿億]", whole):
        value = int("".join(str(HAN[c]) for c in whole))
    else:
        value = section = digit = 0
        unit = 0
        for c in whole:
            if c in HAN:
                digit, unit = HAN[c], unit if HAN[c] else 0
            elif c in "十百千":
                unit = 10 if c == "十" else HAN_BIG[c]
                section, digit = section + (digit or 1) * unit, 0
            else:
                unit = HAN_BIG[c]
                value, section, digit = (value + section + digit) * unit, 0, 0
        value += section + (digit * unit // 10 if unit > 10 else digit)  # 一万五是 15000
    if tail:
        value = Decimal(f"{value}." + "".join(str(HAN[c]) for c in tail))
    return Decimal(value) * scale


def plain(text, mode="", *, days=False):
    """把数词、万、million、几折换成普通数字，好和另一种语言对照。

    不带单位的小数目（two options、第三季度）保持原样，另外返回：对面写成数字时算对上，没写也不算漏。
    """
    loose = set()

    def unit(tail):
        return next((k for k, r in UNITS.items() if r.match(tail.lstrip())), "")

    def note(value, tail):
        near = re.split(r"\d", tail[:22])[0]  # 只看它自己的单位，不带上后面的数
        loose.update(facts(f"{_plain(value)} {near}"))
        loose.add(("", Decimal(value)))

    def settle(match, value, whole):
        """这个数说得够确定就换成数字，否则记下来，保持原样。"""
        tail = match.string[match.end() :]
        kind = "" if re.match(r"\s*real\b", tail, re.I) else unit(tail)  # two real problems
        vague = (
            value == 1 or (kind in ("piece", "box") and value <= 10) or (kind == "%" and value == 100)
        )
        vague = vague or tail[:1] in ("多", "几", "幾", "来", "來")
        dated = NEXT_MONTH.match(tail) or (days and WEEKS.match(tail))
        if not vague and (kind or dated or whole):
            return _plain(value)
        note(value, tail)
        return match[0]

    def off(match):
        said = match[1]
        value = Decimal(5) if said in "对對" else Decimal(said) if said[0].isdigit() else _han(said)
        while value >= 10:
            value /= 10
        return _plain(100 - value * 10) + "% "

    def big(match):
        value = number(match[1], "", "", mode)
        if not isinstance(value, Decimal):
            return match[0]
        scale = 1
        for word in match[2].lower().split():
            scale *= BIG[word]
        if match[3]:
            value += Decimal("0.5")
        rest = match[4] if scale == 1000 else None
        return _plain(value * scale + int(rest or 0)) + (f" {match[4]}" if match[4] and not rest else "")

    def short(match):
        value = number(match[1], "", "", mode)
        scale = SHORT.get(match[2].strip()) or HAN_BIG[match[2]]
        return _plain(value * scale) if isinstance(value, Decimal) else match[0]

    def words(match):
        found = _spoken(match[0])
        if len(found) == 1:
            value, count = found[0]
            return settle(match, value, count > 1 and value == int(value))
        tail = match.string[match.end() :]
        last = found[-1][0]
        for value, _ in found:
            note(value, tail)
            for scale in (1000, 10**6):  # two and three thousand 是两千到三千
                if value < 1000 and last % scale == 0:
                    note(value * scale, tail)
        return match[0]

    def han(match):
        value = _han(match[0])
        tail = match.string[match.end() :]
        if match.string[: match.start()].endswith("百分之"):
            return _plain(value)
        size = re.search("[十百千万萬亿億]", match[0])
        if not size and len(match[0]) > 1 and "点" not in match[0] and "點" not in match[0]:
            if len(match[0]) == 4 and tail.startswith("年"):
                return _plain(value)
            for c in match[0]:  # 两三天
                note(HAN[c], tail)
            return match[0]
        return settle(match, value, bool(size) and len(match[0]) > 1)

    if "百分之百" in text:
        loose.add(("%", Decimal(100)))
    text = HAN_DATE.sub(lambda m: f"{_plain(_han(m[1]))}月{_plain(_han(m[2]))}日", text)
    text = OFF.sub(off, text)
    text = TENTHS.sub(
        lambda m: _plain((Decimal(m[1]) if m[1][0].isdigit() else _han(m[1])) * 10) + "% ", text
    )
    text = POINT.sub(
        lambda m: (
            f"{SPOKEN[m[1].lower()]}{',' if mode == 'pt' else '.'}"
            + "".join(str(ZERO_TO_NINE[w]) for w in m[2].lower().split())
        ),
        text,
    )
    text = re.sub(r"(\d+)\s*([万萬])\s*(\d)\s*千(?!克)", r"\1.\3\2", text)
    text = IN_BIG.sub(big, text)
    text = IN_HAN_BIG.sub(short, IN_SHORT.sub(short, text))
    text = IN_WORDS.sub(words, text)
    text = IN_HAN.sub(han, text)
    text = re.sub(r"(\d{6,})\s+(?:de|of)\s+", r"\1 ", text)
    for word in re.findall(r"\w+", text.lower()):
        if word in ORDINALS:
            loose.add(("", Decimal(ORDINALS[word])))
    if days:
        text = re.sub(rf"(\d+){WEEKS.pattern}", lambda m: str(int(m[1]) * 7) + " ", text, flags=re.I)
    return text, loose


def _aligned(source, target):
    """两边说法不同、意思一样的：半价和五折，标价的 90% 和九折，两周和 14 天。"""
    if any(OFF.search(s) for s in (source, target)):
        source, target = (
            OF_PRICE.sub(lambda m: _plain(100 - Decimal(m[1].replace(",", "."))) + "% ", s)
            for s in (source, target)
        )
    if any(re.search("[%％折]", s) for s in (source, target)):
        source, target = (HALF_PRICE.sub("50% ", s) for s in (source, target))
    weeks = [bool(WEEKS.search(s)) for s in (source, target)]
    days = [bool(DAYS.search(s)) for s in (source, target)]
    return source, target, weeks[0] != weeks[1] and days[0] != days[1]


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
    source, target, days = _aligned(source, target)
    source, loose_a = plain(source, source_mode, days=days)
    target, loose_b = plain(target, target_mode, days=days)
    a, b = facts(source, source_mode), facts(target, target_mode)
    extra_a, extra_b = a - b, b - a
    a -= Counter({k: n for k, n in extra_a.items() if k in loose_b})
    b -= Counter({k: n for k, n in extra_b.items() if k in loose_a})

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
