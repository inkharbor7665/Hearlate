"""存档文件夹里各个文件叫什么。

新会议按界面语言起名，译名跟界面文案一样放在 strings.*.json。已有的会议一直用它原来那种语言的名字：
换了界面语言再改名或重写纪要，也不会在同一个文件夹里多出一套文件。代码里一律用中文名指代。
"""

from pathlib import Path

from . import i18n
from .i18n import t

DATA = "会议数据.json"
TEXT = "全文.txt"
SUMMARY = "会议纪要.docx"
AUDIO = "录音.m4a"
PAGE = "会议回听.html"
FULL_ZH = "全文_原文与中文.docx"
FULL = "全文_原文与译文.docx"


def name(key, lang=None):
    return t(key, lang=lang)


def find(folder, key):
    """这个文件在文件夹里的实际路径，哪种语言的名字都认。没有时返回 None。"""
    for lang in i18n.VALID_LANGS:
        if (found := Path(folder) / name(key, lang)).is_file():
            return found
    return None


def language(folder):
    """这个文件夹的文件名用的是哪种语言。还没有会议数据的新文件夹用界面语言。"""
    for key in (DATA, TEXT):
        for lang in i18n.VALID_LANGS:
            if (Path(folder) / name(key, lang)).is_file():
                return lang
    return i18n.language()


def path(folder, key):
    """要写这个文件时放在哪。"""
    return Path(folder) / name(key, language(folder))
