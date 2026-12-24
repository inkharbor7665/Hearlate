import contextlib
import csv
import datetime as dt
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "tests")]

from fake_server import FakeServer, chat_reply  # noqa: E402

import hearlate  # noqa: E402
from meeting_translate import (  # noqa: E402
    archive,
    cloud,
    config,
    exports,
    library,
    records,
    templates,
    translation,
)

PARAS = [
    {
        "start": 0.0,
        "end": 4.0,
        "speaker": "对方 1",
        "text": "The price is 20 USD.",
        "zh": "价格是 20 美元。",
    },
    {"start": 3.5, "end": 30.0, "speaker": "对方 10", "text": "=SUM(A1) " + "word " * 60, "zh": "公式"},
    {"start": 31.0, "end": 33.0, "speaker": "我", "text": "好的。", "zh": "好的。"},
]


class Case(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name).resolve()
        self.server = FakeServer()
        self.addCleanup(self.server.close)
        keys = {"OPENAI_API_KEY": "test-key", "DEEPSEEK_API_KEY": "test-key"}
        env = {**keys, "MEETING_HOME": str(self.home), "MEETING_OUTPUT_DIR": "", "MEETING_LOG_DIR": ""}
        for patcher in (patch.dict(os.environ, env), patch.object(cloud.time, "sleep", Mock())):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.configure()

    def configure(self, **values):
        base = {"chat_provider": "deepseek", "chat_base_url": self.server.url}
        base.update(final_asr="openai", live_asr="openai", stt_base_url=self.server.url)
        config.atomic_json(self.home / "config.json", {**base, **values})

    def meeting(
        self, name="周会", summary="## 讨论了什么\n- [00:00] 对方 1 报价，对方 10 没表态", day=1
    ):
        started = dt.datetime(2026, 1, day, 9, 0).astimezone()
        meta = {"name": name, "date_text": f"2026-01-0{day} 09:00", "language": "en"}
        meta["target_language"] = "zh-Hans"
        folder = self.home / "Archives" / f"{name}_2026010{day}-0900"
        archive.write_documents(records.build(meta, PARAS, summary, started, 33.0), folder)
        return folder

    def cli(self, *args):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(io.StringIO()):
            code = hearlate.main(list(args))
        return code, [json.loads(line) for line in out.getvalue().splitlines()]


class TestExports(Case):
    def view(self):
        return records.shown(records.load(self.meeting()))

    def test_subtitles(self):
        srt = exports.render(self.view(), "srt")
        self.assertTrue(
            srt.startswith("1\n00:00:00,000 --> 00:00:03,500\n对方 1：The price is 20 USD.\n价格")
        )
        previous = 0.0
        for a, b, _, lines in exports.cues(PARAS, "both"):
            self.assertLess(a, b)
            self.assertGreaterEqual(a, previous - 1e-6)
            self.assertTrue(all(len(x) <= 130 for x in lines))
            previous = b
        vtt = exports.render(self.view(), "vtt", "target")
        self.assertIn("<v 对方 1>价格是 20 美元。", vtt)
        self.assertNotIn("The price", vtt)

    def test_nothing_lost_when_cutting(self):
        joined = "".join(
            "".join(lines) for _, _, who, lines in exports.cues(PARAS, "source") if "10" in who
        )
        self.assertEqual(joined.replace(" ", ""), PARAS[1]["text"].replace(" ", ""))
        for count in range(1, 9):
            pieces = exports.chop("一二三，四五六。七八", count)
            self.assertEqual((len(pieces), "".join(pieces)), (count, "一二三，四五六。七八"))

    def test_table_markdown_and_text(self):
        table = exports.render(self.view(), "csv")
        rows = list(csv.reader(io.StringIO(table.removeprefix("\ufeff"))))
        self.assertEqual(rows[0], ["开始", "结束", "发言人", "原文", "译文", "备注"])
        self.assertTrue(rows[2][3].startswith("'=SUM"))  # 表格软件不能把发言当公式执行
        md = exports.render(self.view(), "md")
        self.assertTrue(md.startswith("# 周会\n"))
        self.assertIn("> The price is 20 USD.", md)
        self.assertEqual(json.loads(exports.render(self.view(), "json"))["name"], "周会")
        self.assertIn("　　价格是 20 美元。", exports.render(self.view(), "txt"))
        with self.assertRaises(ValueError):
            exports.render(self.view(), "exe")


class TestLibrary(Case):
    def test_rename_speakers_everywhere(self):
        folder = self.meeting()
        code, out = self.cli(
            "rename", str(folder), "--speakers", '{"对方 1":"对方 10","对方 10":"李四","x":"y"}'
        )
        self.assertEqual((code, out[-1]["type"]), (0, "result"))
        meeting = library.show(folder)
        self.assertIn("对方 10 报价，李四 没表态", meeting["summary"])
        self.assertEqual(meeting["speakers"], {"对方 1": "对方 10", "对方 10": "李四"})
        self.assertEqual(meeting["paragraphs"][1]["speaker"], "对方 10")  # 原名还在，能改回来
        self.assertIn("李四", (folder / "全文.txt").read_text())
        self.assertIn("李四", (folder / "会议回听.html").read_text())
        library.rename(folder, {"对方 1": "", "对方 10": ""})
        self.assertEqual(library.show(folder)["speakers"], {})

    def test_edited_word_file_is_kept(self):
        folder = self.meeting()
        doc = folder / "会议纪要.docx"
        doc.write_bytes(b"edited by user")
        later = (folder / records.DATA).stat().st_mtime + 60
        os.utime(doc, (later, later))
        library.rename(folder, name="新名字")
        self.assertEqual((folder / "会议纪要（改过的）.docx").read_bytes(), b"edited by user")
        self.assertNotEqual(doc.read_bytes(), b"edited by user")
        library.rename(folder, name="再改")
        self.assertEqual(len(list(folder.glob("会议纪要*"))), 2)  # 没再改过就不再另存

    def test_list_and_search(self):
        self.meeting("周会", day=1)
        self.meeting("评审", summary="", day=2)
        (self.home / "Archives" / "别的文件夹").mkdir()
        broken = self.home / "Archives" / "坏的"
        broken.mkdir()
        (broken / records.DATA).write_text("{")
        meetings = self.cli("list")[1][-1]["meetings"]
        self.assertEqual([m["name"] for m in meetings], ["评审", "周会"])
        self.assertEqual([m["has_summary"] for m in meetings], [False, True])
        hits = self.cli("search", "PRICE 美元")[1][-1]["hits"]
        self.assertEqual(
            [(h["name"], h["start"], h["where"]) for h in hits],
            [("评审", 0.0, "text"), ("周会", 0.0, "text")],
        )
        self.assertEqual(records.search("报价")[0]["where"], "summary")
        self.assertEqual(len(records.search("a", limit=1)), 1)
        self.assertEqual(records.search("  "), [])

    def test_archive_from_an_older_version(self):
        folder = self.home / "Archives" / "旧会议_20250101-0900"
        folder.mkdir(parents=True)
        (folder / "全文.txt").write_text(
            "旧会议　2025-01-01 09:00　时长 01:05\n待补：纪要\n\n"
            "[00:03] 对方：Hello: there\n　　【数字待核实】\n　　你好\n[01:00] 我：好\n"
        )
        meeting = library.show(folder)
        self.assertEqual((meeting["name"], meeting["duration"]), ("旧会议", 65.0))
        self.assertEqual(
            [(p["start"], p["speaker"], p["zh"]) for p in meeting["paragraphs"]],
            [(3.0, "对方", "你好"), (60.0, "我", "好")],
        )

    def test_only_touches_the_archive_folder(self):
        outside = self.home / "outside"
        outside.mkdir()
        (outside / "全文.txt").write_text("x")
        link = self.home / "Archives" / "link"
        self.meeting()
        link.symlink_to(outside)
        for folder in (outside, link, self.home / "Archives", self.home / "Archives/../outside"):
            code, out = self.cli("show", str(folder))
            self.assertEqual((code, out[-1]["type"]), (1, "error"))

    def test_translate_to_another_language(self):
        folder = self.meeting()
        self.server.replies["/chat/completions"] = chat_reply('{"t":["値段は20ドル。","数式","はい。"]}')
        self.assertEqual(self.cli("translate", str(folder), "--target", "ja")[0], 0)
        self.assertIn("Japanese", self.server.json()["messages"][0]["content"])
        meeting = library.show(folder)
        self.assertEqual((meeting["target_language"], meeting["paragraphs"][2]["zh"]), ("ja", "はい。"))
        self.assertTrue((folder / "全文_原文与译文.docx").is_file())
        before = (folder / records.DATA).read_bytes()
        self.server.replies["/chat/completions"] = (500, {})
        code, out = self.cli("translate", str(folder), "--target", "ko")
        self.assertEqual((code, (folder / records.DATA).read_bytes()), (1, before))  # 没翻成就不动存档
        self.assertIn("没有改动", out[-1]["message"])

    def test_rewrite_summary_and_ask(self):
        folder = self.meeting()
        self.server.replies["/chat/completions"] = chat_reply(
            "## 客户需求\n- [00:00] 便宜\n- [09:99] 编的"
        )
        summary = self.cli("summarize", str(folder), "--template", "sales", "--instructions", "写短点")[
            1
        ][-1]["summary"]
        self.assertIn("- 〔时间待核实〕 编的", summary)
        prompt = self.server.json()["messages"][0]["content"]
        self.assertIn("## 客户的顾虑和反对意见", prompt)
        self.assertIn("写短点", prompt)
        self.assertEqual(library.show(folder)["template"], "sales")
        self.server.replies["/chat/completions"] = chat_reply("20 美元 [00:00]，也许 [05:00]")
        answer = self.cli("ask", str(folder), "多少钱？")[1][-1]["answer"]
        self.assertEqual(answer, "20 美元 [00:00]，也许 〔时间待核实〕")
        self.server.replies["/chat/completions"] = (401, {})
        self.assertIn("不认这个密钥", self.cli("ask", str(folder), "?")[1][-1]["message"])

    def test_long_meeting_on_a_local_model(self):
        lines = [f"[00:{i:02d}] 对方：" + "字" * 40 + (" 交货日期" if i == 7 else "") for i in range(60)]
        kept = translation.relevant(lines, "交货日期是哪天", 400)
        self.assertIn(lines[7], kept)
        self.assertLessEqual(sum(map(len, kept)), 400)
        parts = translation.split_lines(lines, 500)
        self.assertEqual("\n".join(parts), "\n".join(lines))
        self.assertGreater(len(parts), 1)

    def test_custom_templates(self):
        self.assertEqual(templates.pick("没有的")["id"], "general")
        own = [{"id": "mine", "name": "我的", "sections": ["甲", "乙"]}]
        (self.home / "templates.json").write_text(json.dumps(own))
        self.assertEqual(templates.pick("mine")["sections"], ["甲", "乙"])
        (self.home / "templates.json").write_text('[{"id":"bad"}]')
        self.assertIn("general", templates.load())
        self.assertIn("general", [t["id"] for t in self.cli("templates")[1][-1]["templates"]])


class TestImport(Case):
    def speech_file(self):
        path = self.home / "talk.aiff"
        done = subprocess.run(
            ["/usr/bin/say", "-o", str(path), "The price is twenty dollars. We ship on Monday."],
            check=False,
            capture_output=True,
        )
        if done.returncode or not path.is_file() or path.stat().st_size < 20000:
            self.skipTest("这台机器不能合成语音")
        return path

    def test_import_from_start_to_finish(self):
        source = self.speech_file()
        before = source.read_bytes()
        self.server.replies["/audio/transcriptions"] = {
            "text": "The price is 20 dollars. We ship on Monday."
        }

        def chat(sent):
            system = json.loads(sent["body"])["messages"][0]["content"]
            return chat_reply(
                "## 讨论\n- [00:00] 价格"
                if "会议记录员" in system
                else '{"t":["价格是 20 美元。周一发货。"]}'
            )

        self.server.replies["/chat/completions"] = chat
        code, out = self.cli("import", str(source), "--name", "导入测试", "--language", "en")
        self.assertEqual((code, out[-1]["type"]), (0, "result"), out[-1])
        self.assertIn("progress", [line["type"] for line in out])
        folder = Path(out[-1]["folder"])
        meeting = library.show(folder)
        self.assertEqual(meeting["name"], "导入测试")
        self.assertEqual({p["speaker"] for p in meeting["paragraphs"]}, {"发言人"})
        self.assertIn("gpt-transcribe", meeting["engine_note"])
        for name in ("录音.m4a", "字幕.srt", "会议记录.md", "会议纪要.docx", "会议回听.html"):
            self.assertTrue((folder / name).is_file(), name)
        self.assertEqual(source.read_bytes(), before)

    def test_unreadable_file(self):
        bad = self.home / "bad.mp3"
        bad.write_bytes(b"not audio" * 100)
        code, out = self.cli("import", str(bad))
        self.assertEqual((code, out[-1]["type"]), (1, "error"))
        self.assertIn("读不了这个文件", out[-1]["message"])
        self.assertEqual(list((self.home / "录制中").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
