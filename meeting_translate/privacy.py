"""发给云端模型前遮住手机号、邮箱、证件号和银行卡号，回来再换回原文。

规则和根目录的 Privacy.swift 一致，两边用 tests/privacy_cases.json 一起测。
只认得出格式固定的号码。姓名、地址、公司名遮不住；用云端识别时，录音本身也照样会上传。
"""

import datetime as dt
import re

_DIGITS = "零〇一二三四五六七八九幺"
# 按顺序试，前面的优先。证件号和卡号还要过一遍校验，免得把订单号当成卡号
RULES = [
    ("EMAIL", re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")),
    ("ID", re.compile(r"(?<![0-9A-Za-z])[0-9]{17}[0-9Xx](?![0-9A-Za-z])")),
    ("CARD", re.compile(r"(?<![0-9A-Za-z.+-])[0-9](?:[ -]?[0-9]){12,18}(?![0-9A-Za-z])")),
    ("PHONE", re.compile(r"(?<![0-9A-Za-z.])\+[0-9]{1,3}(?:[ .()-]{0,2}[0-9]){7,12}(?![0-9A-Za-z])")),
    ("PHONE", re.compile(r"(?<![0-9A-Za-z.-])1[3-9][0-9](?:[ -]?[0-9]{4}){2}(?![0-9A-Za-z])")),
    (
        "PHONE",
        re.compile(
            r"(?<![0-9A-Za-z.-])(?:\([0-9]{3}\) ?|[0-9]{3}[.-])[0-9]{3}[.-][0-9]{4}(?![0-9A-Za-z])"
        ),
    ),
    ("PHONE", re.compile(f"(?<![{_DIGITS}])[{_DIGITS}]{{11}}(?![{_DIGITS}])")),
]
TOKEN = re.compile(r"(?:EMAIL|ID|CARD|PHONE)_([0-9]+)")


def _is_id(text):
    """中国身份证号：第 7 到 14 位是生日，最后一位是校验码。"""
    try:
        dt.date(int(text[6:10]), int(text[10:12]), int(text[12:14]))
    except ValueError:
        return False
    total = sum(int(c) * (2 ** (17 - i) % 11) for i, c in enumerate(text[:17]))
    return "10X98765432"[total % 11] == text[17].upper()


def _is_card(text):
    """银行卡号的校验（Luhn）。"""
    digits = [int(c) for c in text if c.isdigit()]
    odd, even = digits[-1::-2], digits[-2::-2]
    return digits[0] != 0 and (sum(odd) + sum(sum(divmod(2 * d, 10)) for d in even)) % 10 == 0


_CHECKS = {"ID": _is_id, "CARD": _is_card}


class Mask:
    """一次请求用一个。同一个号码始终换成同一个代号，模型才知道说的是同一个。"""

    def __init__(self):
        self.tokens = {}  # 原文 → 代号
        self.last = 0

    def hide(self, text):
        # 原文里本来就有的代号不能再用，否则换回来时会弄错
        self.last = max([self.last, *(int(n) for n in TOKEN.findall(text))])
        for kind, pattern in RULES:
            check = _CHECKS.get(kind)

            def swap(m, kind=kind, check=check):
                found = m.group()
                if check and not check(found):
                    return found
                if found not in self.tokens:
                    self.last += 1
                    self.tokens[found] = f"{kind}_{self.last}"
                return self.tokens[found]

            text = pattern.sub(swap, text)
        return text

    def show(self, text):
        back = {token: found for found, token in self.tokens.items()}
        return TOKEN.sub(lambda m: back.get(m.group(), m.group()), text)
