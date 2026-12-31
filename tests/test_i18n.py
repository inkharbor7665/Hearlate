"""Python 后端多语言、译文完整性、陷阱回归、四语存档/导出/MCP 及跨语言数字核对测试。"""

import ast
import io
import json
import os
import re
import sys
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import hearlate  # noqa: E402
import install_local  # noqa: E402
from meeting_translate import (  # noqa: E402
    archive,
    cloud,
    config,
    exports,
    files,
    i18n,
    library,
    mcp,
    push,
    quality,
    records,
    todos,
    trade,
    translation,
)

CJK = re.compile(r"[\u4e00-\u9fff]")
PLACEHOLDER = re.compile(r"\{(\d+)\}")
FILE_KEYS = (
    *(files.DATA, files.TEXT, files.SUMMARY, files.AUDIO, files.PAGE, files.FULL_ZH, files.FULL),
    *exports.FORMATS.values(),
)

# 译文表中合法保留汉字的键（钉钉/飞书自定义机器人关键词安全设置要求中文「会议纪要」）
TRANSLATION_CJK_WHITELIST = {
    "在群设置里添加自定义机器人，把它给的地址粘到这里。安全设置选加签的，再填 SEC 开头的密钥；选关键词的，填「会议纪要」。",
    "机器人设了关键词，请加上「会议纪要」",
    "没通过机器人的安全设置。请检查加签密钥，或把「会议纪要」加进关键词",
}

# Python 源码中未经过 t() 的含汉字字面量白名单（按相对路径分类并说明原因）：
# - archive.py: 录制目录名「录制中」、中文版全文.txt 分隔符、存档标记「我」
# - assistant.py: 发给模型的中文提示词与标题清理正则、录制目录名「录制中」、存档标记「我」
# - files.py: 存档文件名的键（使用时走 t()）
# - exports.py: 导出文件名的键（使用时走 t()）、中文版双语全文.txt 分隔符
# - i18n.py: 语言与发言人/待补内部映射键（实际显示走 t()）
# - library.py: 临时目录名、存档发言人与待补标记解析
# - local.py: 片尾话过滤正则、存档内部未听清标记
# - i18n.py 另有存档标记「〔时间待核实〕」，只在 summary_display 里替换
# - notes.py: 拼入模型提示词的笔记标注
# - pipeline.py: 存档发言人与待补内部标记
# - privacy.py: 中文数字脱敏字符集
# - providers.py: 发给模型的中文目标语言名
# - push.py: 静态表键（使用时走 t()）、钉钉/飞书必带关键词「会议纪要」、存档标记清理
# - quality.py / trade.py: 单位/数字/数词/币种/日期匹配正则与内部中文警告标记（给人看出口走 i18n.warnings_text）
# - records.py: 存档发言人标记
# - todos.py: 纪要待办小节标题匹配正则、存档标记清理
# - transcription.py: 存档声道发言人判断
# - translation.py: 发给模型的提示词与资料格式、存档内部失败标记
PY_CJK_WHITELIST = {
    "meeting_translate/archive.py": {
        "我",
        "\u3000时长 ",
        "录制中",
    },
    "meeting_translate/files.py": {
        "会议数据.json",
        "全文.txt",
        "会议纪要.docx",
        "录音.m4a",
        "会议回听.html",
        "全文_原文与中文.docx",
        "全文_原文与译文.docx",
    },
    "meeting_translate/assistant.py": {
        "__prompts__",  # 全部提示词常量、拼接资料标签、标题正则、录制目录与「我」
    },
    "meeting_translate/exports.py": {
        "字幕.srt",
        "字幕.vtt",
        "会议记录.md",
        "全文.csv",
        "会议记录.json",
        "双语全文.txt",
        "\u3000时长 ",
    },
    "meeting_translate/i18n.py": {
        "录制中",
        "〔时间待核实〕",
        "自动识别",
        "简体中文",
        "繁体中文",
        "我",
        "对方",
        "现场",
        "发言人",
        "对方 ",
        "现场 ",
        "发言人 ",
        "对方 {0}",
        "现场 {0}",
        "发言人 {0}",
        "待补：",
        "翻译",
        "译文",
        "待补",
        "（听不清，请听录音）",
        "（翻译失败）",
    },
    "meeting_translate/library.py": {
        "发言人",
        "对方",
        "我",
        "现场",
        "重新识别",
        "录制中",
        "待补：",
        "纪要",
        "翻译",
        "导入",
    },
    "meeting_translate/local.py": {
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
        r"""\W*(?:
    (?:https?://)?(?:[\w-]+\.)+(?:com|org|net|tv|br|cn|io)(?:/\S*)?
    |(?:legendas?|subt[ií]tulos|subtitles|captions)\s+(?:pel[ao]|por|by)(?-i:(?:\s+[A-ZÀ-Ö][\w-]+){2,3})
    |字幕\s*(?:由|by|:|：).{0,20}(?:社区|社群|字幕组)\s*(?:提供|制作)?
    )\W*""",
        "（听不清，请听录音）",
    },
    "meeting_translate/notes.py": {"（用户记了：", "（用户标了重点）"},
    "meeting_translate/pipeline.py": {"对方", "我", "现场", "发言人", "翻译", "纪要", "译文", "待补："},
    "meeting_translate/privacy.py": {"零〇一二三四五六七八九幺"},
    "meeting_translate/providers.py": {
        "简体中文",
        "Simplified Chinese (简体中文)",
        "繁体中文",
        "Traditional Chinese (繁體中文)",
    },
    "meeting_translate/push.py": {
        "由 AI 根据录音整理，可能有认错的地方。",
        "飞书",
        "钉钉",
        "企业微信",
        "自定义地址",
        "签名不对，请检查签名密钥和电脑时间",
        "机器人设了 IP 白名单，这台电脑不在里面",
        "机器人设了关键词，请加上「会议纪要」",
        "没通过机器人的安全设置。请检查加签密钥，或把「会议纪要」加进关键词",
        "机器人地址不对，或机器人已被移除",
        "发得太频繁，请过一会儿再试",
        "〔时间待核实〕",
        "会议纪要",
        " (会议纪要)",
    },
    "meeting_translate/quality.py": {
        r"US\$|\bUSD\b|美元|美金",
        r"(?<![a-z])R\$|\bBRL\b|雷亚尔|巴币|巴西币|\breais\b",
        r"(?<![a-z])kg(?![a-z])|公斤|千克|\bquilos?\b",
        r"(?<![a-z])mg(?![a-z])|毫克",
        r"(?<![a-z])g(?![a-z])|(?<!千)(?<!毫)克|\bgramas?\b",
        r"(?<![a-z])t(?![a-z])|吨|\btoneladas?\b",
        r"%|％|百分之|\bpor cento\b",
        "说话人待核实",
        "翻译待补",
        "〔时间待核实〕",
        "时间待核实",
        " 〔时间待核实〕",
        "付款条件待核实",
        "折扣待核实",
        "金额待核实",
        r"美分|美元|美金|\bUSD\b|US\$|\bdollars?\b|d[óo]lar",
    },
    "meeting_translate/records.py": {
        "我",
        "对方",
        "现场",
        "发言人",
    },
    "meeting_translate/todos.py": {
        "〔时间待核实〕",
        r"要做的事|待办|行动项|下一步|约定的事|接下来的计划|布置的作业"
        r"|\b(?:action items?|next steps?|to-?dos?|tasks)\b"
        r"|\b(?:pr[oó]ximos pasos|siguientes pasos|tareas|elementos de acci[oó]n|puntos de acci[oó]n|acciones a seguir|plan de acci[oó]n)\b"
        r"|\b(?:pr[oó]ximos passos|tarefas|pend[eê]ncias|itens de a[cç][aã]o|pontos de a[cç][aã]o|a[cç][oõ]es a tomar|plano de a[cç][aã]o)\b",
    },
    "meeting_translate/trade.py": {
        r"(?<!\d)(\d{4})\s*[-/.年]\s*(\d{1,2})\s*[-/.月]\s*(\d{1,2})\s*日?(?!\d)",
        r"(?<!\d)(\d{1,2})\s*月\s*(\d{1,2})\s*[日号]",
        r"US\$|(?<![A-Za-z])\$|USD|dollars?|d[óo]lar(?:es)?|美元|美金",
        r"R\$|BRL|reais|real|雷亚尔|巴西币|巴币",
        "€|EUR|euros?|欧元",
        "CNY|RMB|yuan|人民币|元人民币|元|￥",
        "£|GBP|英镑",
        "t|tons?|tonnes?|toneladas?|吨",
        "kg|kilograms?|quilos?|kilos?|公斤|千克",
        "mg|毫克",
        "g|grams?|gramas?|克",
        "boxes|box|caixas?|cajas?|cartons?|箱",
        "pieces?|pcs|units?|unidades?|件",
        "%|％|percent|por cento|por ciento|百分之",
        r"(US\$|R\$|USD|BRL|EUR|CNY|RMB|GBP|€|￥|£|人民币|百分之|(?<![A-Za-z])\$)\s*$",
        "[一-鿿]",
        "百",
        "千",
        "万",
        "萬",
        "百万",
        "千万",
        "亿",
        "億",
        r")\s*(百万|千万|[万萬亿億]|[百千](?![分克瓦米卡伏赫焦帕字]))",
        "[一二两兩三四五六七八九十](?:[零〇一二两兩三四五六七八九十百万萬亿億]|千(?![克瓦米卡伏赫焦帕字]))*(?:[点點][零〇一二三四五六七八九]+[万萬亿億]?)?",
        "零一二三四五六七八九",
        "两",
        "兩",
        "([一二三四五六七八九十]{1,2})月([一二三四五六七八九十]{1,3})[日号]",
        r"(\d+(?:\.\d+)?|[一二三四五六七八九]+|对|對)\s*折(?![扣叠疊页頁])",
        r"(\d+(?:\.\d+)?|[一二两兩三四五六七八九])\s*成(?![本为為立功熟交员員果都不品长長分])",
        r"\bhalf(?:\s+the)?\s+price\b|\bhalf\s+off\b|\bmetade\s+do\s+preço\b|\bmitad\s+de(?:l|\s+su)?\s+precio\b|半价|半價|价格的一半|一半的?价格",
        r"\s*(?:weeks?\b|semanas?\b|周(?!年)|週(?!年)|个?星期|个?礼拜)",
        r"(?:\bdays?|\bd[ií]as?)\b|天",
        "點",
        "点",
        "[十百千万萬亿億]",
        "十百千",
        "十",
        "多",
        "几",
        "幾",
        "来",
        "來",
        "对對",
        "百分之",
        "年",
        "百分之百",
        "月",
        "日",
        r"(\d+)\s*([万萬])\s*(\d)\s*千(?!克)",
        "[%％折]",
        r"运费|运输费|\b(?:frete|freight|shipping|flete)\b",
        r"总额|总价|合计|\btotal\b",
        r"样品|样本|\b(?:samples?|amostras?|muestras?)\b",
        r"订单|订货|\b(?:orders?|pedidos?)\b",
        r"预付|[定订]金|\b(?:deposit|entrada|anticipo)\b",
        r"尾款|余款|\b(?:balance|restante|saldo)\b",
        "数字待核实",
        "单位或币种待核实",
        "数字对应项目待核实",
        r"(?:/|\bper\s+|\bpor\s+|每)\s*",
    },
    "meeting_translate/transcription.py": {"对方", "我"},
    "meeting_translate/translation.py": {
        "__prompts__",  # 全部提示词常量、逐字记录喂给模型的格式、内部失败标记
    },
}
# 付款条件和折扣认可的说法直接从表里取；提醒语在下面的 used 里要求有译文
PY_CJK_WHITELIST["meeting_translate/quality.py"] |= {accepted for _, _, accepted, _ in quality.TERMS}


def _scan_py_strings(path: Path):
    """扫描一个 .py 文件：返回 (t() 用的键集合, 未走 t() 的含汉字字面量列表)。"""
    tree = ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
    skip = set()
    used = set()
    for node in ast.walk(tree):
        if isinstance(node, (ast.Module, ast.ClassDef, ast.FunctionDef, ast.AsyncFunctionDef)):
            if (
                node.body
                and isinstance(node.body[0], ast.Expr)
                and isinstance(node.body[0].value, ast.Constant)
                and isinstance(node.body[0].value.value, str)
            ):
                skip.add(id(node.body[0].value))
        if isinstance(node, ast.Call):
            fn = node.func
            name = (
                fn.id if isinstance(fn, ast.Name) else (fn.attr if isinstance(fn, ast.Attribute) else "")
            )
            if (
                name == "t"
                and node.args
                and isinstance(node.args[0], ast.Constant)
                and isinstance(node.args[0].value, str)
            ):
                used.add(node.args[0].value)
                skip.add(id(node.args[0]))
    raw_cjk = []
    for node in ast.walk(tree):
        if isinstance(node, ast.Constant) and isinstance(node.value, str) and id(node) not in skip:
            if CJK.search(node.value):
                raw_cjk.append((node.lineno, node.value))
    return used, raw_cjk


def _sample_meeting():
    return {
        "version": 1,
        "name": "Northport Sync",
        "source": "",
        "original": "",
        "started": "2026-03-02T10:00:00+00:00",
        "date_text": "2026-03-02 10:00",
        "duration": 141.0,
        "language": "en",
        "target_language": "es",
        "engine_note": i18n.t(
            "{0}，{1} 翻译，{2} 生成纪要",
            i18n.t("{0} 识别", "xAI Grok"),
            "deepseek-flash",
            "deepseek-flash",
        ),
        "note": "待补：翻译；" + i18n.t("{0}有 1 分钟有声音但没认出字", i18n.speaker("我")),
        "template": "general",
        "speakers": {"对方 1": "Elena"},
        "usage": {},
        "summary": "## Summary\n- [ ] Send contract by Friday [00:10]\n- Unverified item 〔时间待核实〕",
        "chapters": [{"start": 0.0, "title": "Pricing"}],
        "notes": [{"at": 10.0, "text": "Check freight"}],
        "paragraphs": [
            {
                "start": 0.0,
                "end": 5.0,
                "speaker": "对方 1",
                "text": "The quote is USD 48,500.",
                "zh": "La oferta es de 48.500 USD.",
            },
            {
                "start": 10.0,
                "end": 16.0,
                "speaker": "我",
                "text": "We will send the contract on Friday.",
                "zh": "Enviaremos el contrato el viernes.",
                "uncertain": True,
                "mic_original": "We will send the contract.",
            },
            {
                "start": 20.0,
                "end": 25.0,
                "speaker": "对方 2",
                "text": "USD 1.125 per kg.",
                "zh": "USD 1,250 por kg.",
            },
            {
                "start": 30.0,
                "end": 35.0,
                "speaker": "对方 2",
                "text": "Missing line",
                "zh": "（翻译失败）",
                "translation_failed": True,
            },
            {
                "start": 40.0,
                "end": 44.0,
                "speaker": "现场",
                "text": "（听不清，请听录音）",
                "zh": "（听不清，请听录音）",
                "unclear": True,
            },
        ],
    }


class TestI18nTablesAndScanner(unittest.TestCase):
    def test_tables_complete_and_py_cjk_literals_whitelisted(self):
        langs = ("en", "es", "pt-BR")
        tables = {
            lang: json.loads(
                (ROOT / f"meeting_translate/strings.{lang}.json").read_text(encoding="utf-8")
            )
            for lang in langs
        }
        en_keys = set(tables["en"])
        self.assertEqual(en_keys, set(tables["es"]))
        self.assertEqual(en_keys, set(tables["pt-BR"]))
        for lang in langs:
            keys = list(tables[lang].keys())
            self.assertEqual(keys, sorted(keys), f"strings.{lang}.json 键未排序")

        py_files = sorted([*ROOT.glob("*.py"), *(ROOT / "meeting_translate").glob("*.py")])
        used = set()
        for path in py_files:
            rel = path.relative_to(ROOT).as_posix()
            file_used, raw_cjk = _scan_py_strings(path)
            used |= file_used
            allowed = PY_CJK_WHITELIST.get(rel, set())
            if "__prompts__" in allowed:
                continue
            for lineno, text in raw_cjk:
                self.assertIn(
                    text, allowed, f"未走 t() 且不在白名单的汉字字面量 {rel}:{lineno}: {text!r}"
                )

        for item in json.loads((ROOT / "meeting_translate/languages.json").read_text(encoding="utf-8")):
            used.add(item["name"])
        used.update(push.REASONS.values())
        used.add(push.FOOT)
        used.update(FILE_KEYS)
        used.update(
            [
                "说话人待核实",
                "翻译待补",
                "数字待核实",
                "单位或币种待核实",
                "数字对应项目待核实",
                "付款条件待核实",
                "折扣待核实",
                "金额待核实",
                "（听不清，请听录音）",
                "（翻译失败）",
                "待补：{0}",
                "待补",
                "；",
                "、",
            ]
        )
        for key in sorted(used):
            for lang in langs:
                self.assertIn(key, tables[lang], f"缺少译文 [{lang}]: {key!r}")

        for key in en_keys:
            expected = set(PLACEHOLDER.findall(key))
            for lang in langs:
                val = tables[lang][key]
                self.assertTrue(val.strip(), f"空译文 [{lang}]: {key!r}")
                self.assertEqual(
                    set(PLACEHOLDER.findall(val)), expected, f"占位符不一致 [{lang}]: {key!r}"
                )
                if CJK.search(val):
                    self.assertIn(
                        key, TRANSLATION_CJK_WHITELIST, f"译文残留汉字 [{lang}]: {key!r} -> {val!r}"
                    )

    def test_archive_file_names_are_safe_and_unique(self):
        for lang in i18n.VALID_LANGS:
            names = [files.name(key, lang) for key in FILE_KEYS]
            self.assertEqual(len({n.casefold() for n in names}), len(names), lang)
            for key, name in zip(FILE_KEYS, names, strict=True):
                self.assertEqual(Path(name).suffix, Path(key).suffix)
                self.assertEqual(archive.safe_name(name), name)
        # 靠这两份认出文件夹用的是哪种语言，不能重名
        for key in (files.DATA, files.TEXT):
            self.assertEqual(len({files.name(key, lang) for lang in i18n.VALID_LANGS}), 4)

    def test_i18n_resolution_and_formatting(self):
        self.assertEqual(i18n.match(["en-US", "zh-Hans-CN"]), "en")
        self.assertEqual(i18n.match(["es-MX", "en-US"]), "es")
        self.assertEqual(i18n.match(["pt-PT"]), "pt-BR")
        self.assertEqual(i18n.match(["zh-Hant-TW"]), "zh-Hans")
        self.assertEqual(i18n.match(["fr-FR", "de-DE"]), "en")
        self.assertEqual(i18n.resolve(setting="es", env="pt-BR", preferred=["zh-Hans"]), "pt-BR")
        self.assertEqual(i18n.resolve(setting="es", env="auto", preferred=["zh-Hans"]), "zh-Hans")
        self.assertEqual(i18n.resolve(setting="invalid", env="", preferred=["es-419"]), "es")
        # 单遍替换：参数里的 {1} 不能被二次替换
        self.assertEqual(i18n.t("{0}，时长 {1}", "{1}", "02:00", lang="en"), "{1}, duration 02:00")
        # 缺键回退中文不崩溃，中文直接返回原文
        self.assertEqual(i18n.t("不存在的测试键 {0}", 3, lang="en"), "不存在的测试键 3")
        self.assertEqual(i18n.t("配置项 {0} 无效", "x", lang="zh-Hans"), "配置项 x 无效")

    def test_new_install_is_chinese_and_old_users_keep_their_language(self):
        """和 LiveTests.swift 第 5 组一一对应。系统语言固定成英语，看得出有没有跟随系统。"""
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.dict(os.environ, MEETING_UI_LANG="", MEETING_OUTPUT_DIR="", MEETING_LOG_DIR=""),
            patch.object(i18n, "_system_languages", return_value=("en-US",)),
        ):
            root = Path(tmp)

            def use(name, settings=None, archive=None):
                home = root / name
                home.mkdir()
                if settings is not None:
                    (home / "config.json").write_text(settings, encoding="utf-8")
                if archive:
                    (home / archive / "旧会议_20250101").mkdir(parents=True)
                os.environ["MEETING_HOME"] = str(home)
                return home

            home = use("new")
            self.assertEqual(i18n.language(), "zh-Hans")
            config.init_first_run()
            values = json.loads((home / "config.json").read_text(encoding="utf-8"))
            self.assertEqual(
                values,
                {
                    "ui_language": "zh-Hans",
                    "target_language": "zh-Hans",
                    "choose_language": True,
                    "live_asr": "openai",
                    "final_asr": "openai",
                    "chat_provider": "openai",
                    "service_route": "own_keys",
                },
            )
            self.assertEqual(config.load_config()["target_language"], "zh-Hans")
            (home / "Archives" / "新会议_20261228").mkdir(parents=True)
            self.assertEqual(i18n.language(), "zh-Hans")

            old = {
                "old-no-ui-language": '{"language":"en"}',
                "old-auto": '{"ui_language":"auto","target_language":"en"}',
            }
            for name, text in old.items():
                home = use(name, settings=text)
                config.init_first_run()
                self.assertEqual((home / "config.json").read_text(encoding="utf-8"), text)
                self.assertEqual(i18n.language(), "en", name)

            use("old-chosen", settings='{"ui_language":"es","target_language":"pt"}')
            config.init_first_run()
            self.assertEqual(i18n.language(), "es")
            self.assertEqual(config.load_config()["target_language"], "pt")

            for folder in ("Archives", "录制中"):
                home = use(f"old-{folder}", archive=folder)
                config.init_first_run()
                self.assertFalse((home / "config.json").exists())
                self.assertEqual(i18n.language(), "en", folder)

            home = use("custom-output")
            (root / "elsewhere" / "旧会议").mkdir(parents=True)
            with patch.dict(os.environ, MEETING_OUTPUT_DIR=str(root / "elsewhere")):
                self.assertEqual(i18n.language(), "en")

            use("env")
            with patch.dict(os.environ, MEETING_UI_LANG="es"):
                self.assertEqual(i18n.language(), "es")

    def test_config_tolerates_empty_or_invalid_ui_language(self):
        with tempfile.TemporaryDirectory() as tmp, patch.dict(os.environ, MEETING_HOME=tmp):
            for value in ("", "   ", "fr", 123, None):
                (Path(tmp) / "config.json").write_text(
                    json.dumps({"ui_language": value}), encoding="utf-8"
                )
                cfg = config.load_config()
                self.assertEqual(cfg["ui_language"], "auto")


class TestTrapsAndLocalization(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        env = patch.dict(
            os.environ,
            MEETING_HOME=str(self.home),
            MEETING_OUTPUT_DIR="",
            MEETING_LOG_DIR="",
            MEETING_UI_LANG="en",
        )
        env.start()
        self.addCleanup(env.stop)

    def _run_cli(self, *argv):
        buf = io.StringIO()
        with patch.object(sys, "stdout", buf):
            code = hearlate.main(list(argv))
        return code, [json.loads(line) for line in buf.getvalue().splitlines() if line.strip()]

    def test_trap1_hearlate_errors_structured_in_english(self):
        # 面向用户的异常（UserError / UserValueError / UserFileNotFoundError / MissingKeyError / PermanentError）在英文界面直接显示英文报错
        code, lines = self._run_cli("show", str(self.home / "Archives/missing"))
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["message"], "Meeting archive not found")

        (self.home / "config.json").write_text('{"live_asr":"bad"}', encoding="utf-8")
        code, lines = self._run_cli("list")
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["message"], "Invalid speech provider")
        (self.home / "config.json").unlink()

        with patch.object(
            hearlate,
            "run",
            side_effect=cloud.MissingKeyError(
                i18n.t("请配置 {0} 的密钥（钥匙串服务名 {1}）", "OpenAI", "s")
            ),
        ):
            code, lines = self._run_cli("list")
            self.assertEqual(code, 1)
            self.assertIn("Set the API key for OpenAI", lines[-1]["message"])

        with patch.object(
            hearlate,
            "run",
            side_effect=cloud.PermanentError(i18n.t("请先为 {0} 选择模型", "OpenAI"), user_facing=True),
        ):
            code, lines = self._run_cli("list")
            self.assertEqual(code, 1)
            self.assertEqual(lines[-1]["message"], "Choose a model for OpenAI first")

        # Python 自己的英文报错（json 解析、普通 ValueError）绝不能露给用户
        (self.home / "config.json").write_text("{broken json", encoding="utf-8")
        code, lines = self._run_cli("list")
        self.assertEqual(code, 1)
        self.assertEqual(lines[-1]["message"], "Operation failed")
        (self.home / "config.json").unlink()

        with patch.object(hearlate, "run", side_effect=ValueError("secret internal traceback info")):
            code, lines = self._run_cli("list")
            self.assertEqual(code, 1)
            self.assertEqual(lines[-1]["message"], "Operation failed")

    def test_trap2_install_local_json_protocol(self):
        buf = io.StringIO()
        low_disk = Mock(free=100)
        with (
            patch.object(install_local.shutil, "disk_usage", return_value=low_disk),
            patch.object(sys, "stdout", buf),
        ):
            code = install_local.main(["--json"])
        self.assertEqual(code, 1)
        event = json.loads(buf.getvalue().strip().splitlines()[-1])
        self.assertEqual(event["state"], "failed")
        self.assertIn("Not enough disk space", event["message"])

    def test_trap3_and_4_archive_markers_and_prompt_warnings(self):
        # note 里的「待补」前缀和「；」分隔符保持中文，library._settled 照常工作
        note = "待补：翻译、纪要；Me had 2 min of audio with no text recognized"
        self.assertEqual(
            library._settled(note, "翻译"),
            "待补：纪要；Me had 2 min of audio with no text recognized",
        )
        self.assertEqual(
            library._settled(library._settled(note, "翻译"), "纪要"),
            "Me had 2 min of audio with no text recognized",
        )
        # 提示词 transcript_lines 仍用中文标记，而给人看的出口走英文
        p = {
            "start": 0.0,
            "end": 4.0,
            "speaker": "我",
            "text": "USD 1.125 per kg",
            "zh": "USD 1.125 por kg",
            "uncertain": True,
        }
        prompt_line = translation.transcript_lines([p], source_lang="en", target_lang="pt")[0]
        self.assertIn("说话人待核实", prompt_line)
        self.assertIn("数字待核实", prompt_line)
        shown_warn = i18n.warnings_text(quality.warnings(p, "en", "pt"))
        self.assertEqual(shown_warn, "Check speaker, Check numbers")

    def test_trap6_from_text_roundtrip_all_four_languages(self):
        meeting = _sample_meeting()
        for lang, expected_speaker in (
            ("zh-Hans", "我"),
            ("en", "Me"),
            ("es", "Yo"),
            ("pt-BR", "Eu"),
        ):
            with self.subTest(lang=lang), patch.dict(os.environ, MEETING_UI_LANG=lang):
                folder = self.home / f"rt-{lang}"
                with patch.object(archive, "to_docx"):
                    archive.write_documents(meeting, str(folder))
                if lang == "zh-Hans":
                    first_line = (
                        (folder / files.name(files.TEXT)).read_text(encoding="utf-8").splitlines()[0]
                    )
                    self.assertEqual(first_line, "Northport Sync\u30002026-03-02 10:00\u3000时长 02:21")
                (folder / files.name(files.DATA)).unlink()
                loaded = records.load(folder)
                self.assertEqual(loaded["name"], "Northport Sync")
                self.assertEqual(loaded["date_text"], "2026-03-02 10:00")
                self.assertEqual(loaded["started"], "2026-03-02T10:00:00")
                self.assertEqual(loaded["duration"], 141.0)
                self.assertEqual(len(loaded["paragraphs"]), 5)
                self.assertEqual(loaded["paragraphs"][0]["speaker"], "Elena")
                self.assertEqual(loaded["paragraphs"][0]["text"], "The quote is USD 48,500.")
                self.assertEqual(loaded["paragraphs"][0]["zh"], "La oferta es de 48.500 USD.")
                self.assertEqual(loaded["paragraphs"][1]["speaker"], expected_speaker)
                self.assertEqual(loaded["paragraphs"][1]["start"], 10.0)
                # 警告行不能被误当成译文
                self.assertEqual(loaded["paragraphs"][2]["zh"], "USD 1,250 por kg.")

    def test_trap7_todos_multilingual_headings_without_false_positives(self):
        good = """
## Resumen
- Discussed pricing [00:10]
## Dudas pendientes
- Confirm shipping route [00:20]
## Próximos pasos
- Enviar contrato el viernes [00:30]
## Tareas
- Confirmar flete [00:40]
## Próximos passos
- Enviar proposta revisada [00:50]
## Tarefas
- Validar prazo de entrega [01:00]
## Pendências
- Conferir impostos [01:10]
## Decisões
- Keep current supplier [01:20]
"""
        items = todos.of({"summary": good, "speakers": {}})
        texts = [item["text"] for item in items]
        self.assertEqual(
            texts,
            [
                "Enviar contrato el viernes",
                "Confirmar flete",
                "Enviar proposta revisada",
                "Validar prazo de entrega",
                "Conferir impostos",
            ],
        )

    def test_push_keyword_rule_and_webhook_schema(self):
        folder = self.home / "Archives" / "Northport_20260302-1000"
        folder.mkdir(parents=True, exist_ok=True)
        records.save(folder, _sample_meeting())
        for lang in ("en", "es", "pt-BR", "zh-Hans"):
            with self.subTest(lang=lang), patch.dict(os.environ, MEETING_UI_LANG=lang):
                sent = {}

                def fake_post(target, url, body, sent=sent):
                    sent[target] = body

                with (
                    patch.object(
                        push,
                        "_secret",
                        side_effect=lambda t, s="": "http://127.0.0.1/hook" if not s else "",
                    ),
                    patch.object(push, "_post", side_effect=fake_post),
                ):
                    for target in ("feishu", "dingtalk", "wecom", "slack", "webhook"):
                        push.send(str(folder), target)
                self.assertIn("会议纪要", sent["feishu"]["card"]["header"]["title"]["content"])
                self.assertIn("会议纪要", sent["dingtalk"]["markdown"]["title"])
                if lang != "zh-Hans":
                    self.assertNotIn("会议纪要", sent["slack"]["text"])
                    self.assertNotIn("会议纪要", sent["wecom"]["markdown"]["content"])
                    self.assertFalse(CJK.search(sent["slack"]["text"]), f"Slack 残留汉字 ({lang})")
                    self.assertFalse(
                        CJK.search(sent["wecom"]["markdown"]["content"]), f"WeCom 残留汉字 ({lang})"
                    )
                self.assertEqual(
                    set(sent["webhook"].keys()),
                    {"name", "started", "duration", "language", "target_language", "summary", "todos"},
                )

    def test_full_archive_and_all_exports_four_languages(self):
        for lang in ("en", "es", "pt-BR", "zh-Hans"):
            with self.subTest(lang=lang), patch.dict(os.environ, MEETING_UI_LANG=lang):
                meeting = _sample_meeting()
                folder = self.home / f"full-{lang}"
                archive.write_documents(meeting, str(folder), formats=tuple(exports.FORMATS))
                # 文件名跟随界面语言，不多不少
                expected = set(FILE_KEYS) - {files.AUDIO, files.FULL_ZH}
                self.assertEqual(
                    {f.name for f in folder.iterdir()}, {files.name(key, lang) for key in expected}
                )
                if lang == "zh-Hans":
                    continue
                self.assertFalse([f.name for f in folder.iterdir() if CJK.search(f.name)])
                # 检查全部给人看的输出（含 Word XML、HTML、txt、srt、vtt、md、csv）无残留汉字
                for docx_name in (files.name(files.SUMMARY), files.name(files.FULL)):
                    with zipfile.ZipFile(folder / docx_name) as z:
                        xml = z.read("word/document.xml").decode("utf-8")
                    self.assertFalse(
                        CJK.search(xml), f"{docx_name} 残留汉字 ({lang}): {CJK.findall(xml)}"
                    )
                html_text = (folder / files.name(files.PAGE)).read_text(encoding="utf-8")
                self.assertIn(f'src="{files.name(files.AUDIO)}"', html_text)
                self.assertFalse(
                    CJK.search(html_text), f"回听页残留汉字 ({lang}): {CJK.findall(html_text)}"
                )
                for plain in (
                    "全文.txt",
                    "字幕.srt",
                    "字幕.vtt",
                    "会议记录.md",
                    "全文.csv",
                    "双语全文.txt",
                ):
                    content = (folder / files.name(plain)).read_text(encoding="utf-8")
                    self.assertFalse(
                        CJK.search(content), f"{plain} 残留汉字 ({lang}): {CJK.findall(content)}"
                    )
                # 单语 JSON 导出也不含残留汉字
                for mode in ("source", "target"):
                    single = exports.render(records.shown(meeting), "json", mode)
                    self.assertFalse(CJK.search(single), f"json/{mode} 残留汉字 ({lang})")

    def test_mcp_all_four_languages(self):
        folder = self.home / "Archives" / "Northport_20260302-1000"
        folder.mkdir(parents=True, exist_ok=True)
        records.save(folder, _sample_meeting())
        expected_speakers = {
            "en": ("Me", "Other side"),
            "es": ("Yo", "Otra parte"),
            "pt-BR": ("Eu", "Outro lado"),
            "zh-Hans": ("我", "对方"),
        }
        for lang, (me, other) in expected_speakers.items():
            with self.subTest(lang=lang), patch.dict(os.environ, MEETING_UI_LANG=lang):
                init = mcp.respond({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {}})[
                    "result"
                ]
                tools = mcp.respond({"jsonrpc": "2.0", "id": 2, "method": "tools/list", "params": {}})[
                    "result"
                ]["tools"]
                self.assertEqual(
                    [item["name"] for item in tools],
                    ["list_meetings", "search_meetings", "list_todos", "read_meeting"],
                )
                self.assertIn(me, init["instructions"])
                self.assertIn(other, init["instructions"])
                listed = mcp.call("list_meetings", {})["content"][0]["text"]
                searched = mcp.call("search_meetings", {"query": "contract"})["content"][0]["text"]
                todo_text = mcp.call("list_todos", {})["content"][0]["text"]
                summary = mcp.call("read_meeting", {"meeting": folder.name, "part": "summary"})[
                    "content"
                ][0]["text"]
                transcript = mcp.call("read_meeting", {"meeting": folder.name, "part": "transcript"})[
                    "content"
                ][0]["text"]
                self.assertIn(me, transcript)
                self.assertIn(f"{other} 2", transcript)
                self.assertIn(me, searched)
                if lang != "zh-Hans":
                    for label, blob in (
                        ("instructions", init["instructions"]),
                        ("tools", json.dumps(tools, ensure_ascii=False)),
                        ("list", listed),
                        ("search", searched),
                        ("todos", todo_text),
                        ("summary", summary),
                        ("transcript", transcript),
                    ):
                        self.assertFalse(
                            CJK.search(blob), f"MCP {label} 残留汉字 ({lang}): {CJK.findall(blob)}"
                        )

    def test_trade_language_and_dollar_rules(self):
        # auto 或空语言保持原有行为
        self.assertEqual(
            trade.differences("It is USD 1.125 per kg.", "每公斤 1.125 美元。", "auto", "zh-Hans"), []
        )
        self.assertTrue(
            trade.differences("It is USD 1.125 per kg.", "每公斤 1,125 美元。", "auto", "zh-Hans")
        )
        # 单独 $ 对 USD / US$ / dollars / 美元 / $ 不标，对雷亚尔/欧元要标
        self.assertEqual(trade.differences("$48,500", "48,500 dollars", "en", "en"), [])
        self.assertEqual(trade.differences("$48,500", "48,500 美元", "en", "zh-Hans"), [])
        self.assertEqual(trade.differences("$48,500", "$48.500", "en", "pt"), [])
        self.assertTrue(trade.differences("$48,500", "R$ 48.500", "en", "pt"))
        self.assertTrue(trade.differences("$48,500", "48.500 euros", "en", "es"))
