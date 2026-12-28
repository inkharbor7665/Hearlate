import base64
import contextlib
import csv
import datetime as dt
import hashlib
import hmac
import io
import json
import os
import subprocess
import sys
import tempfile
import unittest
import wave
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import parse_qsl

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "tests")]

from fake_server import FakeServer, chat_reply  # noqa: E402

import hearlate  # noqa: E402
from meeting_translate import (  # noqa: E402
    archive,
    assistant,
    cloud,
    config,
    exports,
    files,
    fixes,
    library,
    mcp,
    notes,
    pipeline,
    push,
    quality,
    records,
    templates,
    todos,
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
        env["MEETING_UI_LANG"] = "zh-Hans"  # 这些断言使用中文文案，其他语言由 test_i18n 覆盖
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

    def test_copy_to_notes_folder(self):
        notes = self.home / "Notes"
        folder = self.meeting()
        self.configure(notes_dir=str(notes))
        library.rename(folder, {"对方 1": "Alex"})
        self.assertFalse(notes.exists())  # 文件夹不在（比如外接盘没插）时不擅自新建，存档照常改好
        self.assertEqual(records.load(folder)["speakers"], {"对方 1": "Alex"})
        notes.mkdir()
        library.rename(folder, {"对方 1": "Alex"})
        note = notes / f"{folder.name}.md"
        self.assertIn("Alex", note.read_text(encoding="utf-8"))
        library.rename(folder, {"对方 1": "Sam"})
        self.assertIn("Sam", note.read_text(encoding="utf-8"))
        note.write_text("我的批注", encoding="utf-8")
        library.rename(folder, {"对方 1": "Kim"})
        self.assertEqual(note.read_text(encoding="utf-8"), "我的批注")
        note.unlink()
        library.rename(folder, {"对方 1": "Lee"})
        self.assertEqual(list(notes.iterdir()), [])
        other = self.home / "Other"
        other.mkdir()
        self.configure(notes_dir=str(other))  # 换了笔记文件夹，就在新的里面放一份
        library.rename(folder, {"对方 1": "Lee"})
        self.assertEqual([f.name for f in other.iterdir()], [note.name])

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
        later = (folder / files.DATA).stat().st_mtime + 60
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
        (broken / files.DATA).write_text("{")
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

    def test_recording_gaps_in_archive_and_review(self):
        folder = self.home / "Archives" / "test"
        meta = {
            "date_text": "2026-01-01 09:00",
            "recording_gaps": {"mic": [[64, 65.1]], "system": [[6, 9], [8, 7], [None, 1]]},
        }
        meeting = records.build(meta, PARAS, "## Summary", dt.datetime.now(), 65)
        self.assertEqual(records.gap_marks({}), [])
        self.assertEqual(records.gap_marks({"recording_gaps": {"mic": "bad"}}), [])
        for lang, title, mic in [
            ("zh-Hans", "录音缺失", "麦克风"),
            ("en", "Missing audio", "Microphone"),
            ("pt-BR", "Áudio ausente", "Microfone"),
            ("es", "Audio faltante", "Micrófono"),
        ]:
            with self.subTest(lang=lang), patch.dict(os.environ, MEETING_UI_LANG=lang):
                with patch.object(archive, "to_docx") as doc:
                    archive.write_documents(meeting, folder, ("md", "txt"))
                self.assertEqual(doc.call_count, 2)
                marks = library.show(folder)["gap_marks"]
                self.assertEqual([m["start"] for m in marks], [6, 64])
                self.assertEqual(marks[1]["text"], f"{mic}  01:04–01:06")
                page = (folder / "会议回听.html").read_text(encoding="utf-8")
                self.assertIn('data-sec="4"', page)
                self.assertIn('data-sec="62"', page)
                docs = [call.args[0] for call in doc.call_args_list]
                files = ["全文.txt", "双语全文.txt", "会议记录.md"]
                for text in docs + [page] + [(folder / f).read_text(encoding="utf-8") for f in files]:
                    self.assertIn(title, text)
                    self.assertIn("01:04–01:06", text)
                    self.assertIn("00:06–00:09", text)

    def test_archive_text_with_the_other_kind_of_colon(self):
        """名字和原话里可以有另一种冒号，按第一行认定格式，不逐行猜。"""
        cases = {
            "中文": (
                "旧会议　2025-01-01 09:00　时长 01:05\n\n"
                "[00:03] Alex: Sales：Original: one\n　　译文一\n[00:09] Bo:Ops：Two\n　　译文二\n",
                [("Alex: Sales", "Original: one", "译文一"), ("Bo:Ops", "Two", "译文二")],
            ),
            "英文": (
                "Call | 2025-01-01 09:00 | Duration 01:05\n\n"
                "[00:03] Alex: Preço：12\n    [Check numbers]\n    [aside] Price: 12\n[00:09] Bo:Ops: Two\n",
                [("Alex", "Preço：12", "[aside] Price: 12"), ("Bo:Ops", "Two", "Two")],
            ),
        }
        for name, (text, expected) in cases.items():
            with self.subTest(name):
                folder = self.home / "Archives" / name
                folder.mkdir(parents=True)
                (folder / "全文.txt").write_text(text, encoding="utf-8")
                paras = records.load(folder)["paragraphs"]
                self.assertEqual([(p["speaker"], p["text"], p["zh"]) for p in paras], expected)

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
        before = (folder / files.DATA).read_bytes()
        self.server.replies["/chat/completions"] = (500, {})
        code, out = self.cli("translate", str(folder), "--target", "ko")
        self.assertEqual((code, (folder / files.DATA).read_bytes()), (1, before))  # 没翻成就不动存档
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

    def test_file_names_follow_language_and_stay(self):
        """新会议按界面语言起文件名。以后换了界面语言，同一场会议仍用原来的名字，不会多出一套。"""
        self.configure(exports=["srt"])
        self.server.replies["/audio/transcriptions"] = {"text": "The price is 20 dollars."}

        def chat(sent):
            system = json.loads(sent["body"])["messages"][0]["content"]
            return chat_reply("## Minutes\n- Price" if "会议记录员" in system else '{"t":["二十美元"]}')

        self.server.replies["/chat/completions"] = chat
        source = str(self.speech_file())
        with patch.dict(os.environ, MEETING_UI_LANG="en"):
            code, out = self.cli("import", source, "--language", "en", "--name", "Sync")
            self.assertEqual(code, 0, out[-1])
        folder = Path(out[-1]["folder"])

        def names():
            return {f.name for f in folder.iterdir() if not f.name.startswith(".")}

        made = {
            "Meeting data.json",
            "Minutes.docx",
            "Transcript (original and Chinese).docx",
            "Transcript.txt",
            "Playback.html",
            "Recording.m4a",
            "Captions.srt",
        }
        self.assertEqual(names(), made)
        self.assertIn('src="Recording.m4a"', (folder / "Playback.html").read_text())
        brief = library.show(folder)
        self.assertEqual((brief["has_audio"], brief["audio"]), (True, "Recording.m4a"))

        for lang in ("es", "zh-Hans"):
            with self.subTest(lang=lang), patch.dict(os.environ, MEETING_UI_LANG=lang):
                self.assertEqual(self.cli("rename", str(folder), "--name", lang)[0], 0)
                self.assertEqual(names(), made)
                self.assertEqual(records.load(folder)["name"], lang)
                self.assertIn('src="Recording.m4a"', (folder / "Playback.html").read_text())
        self.assertEqual(library.export(folder, "srt").name, "Captions.srt")

        # 重新识别走另一条保存的路，也更新原来那几份，另存的旧数据用同一种语言命名
        code, out = self.cli("redo", str(folder), "--language", "en")
        self.assertEqual((code, out[-1].get("folder")), (0, str(folder)), out[-1])
        (backup,) = names() - made
        self.assertTrue(backup.startswith("Meeting data (before re-transcribing, "), backup)
        self.assertEqual(len(records.every()), 1)

        # 在 Word 里改过的先另存
        later = (folder / "Meeting data.json").stat().st_mtime + 60
        (folder / "Minutes.docx").write_bytes(b"edited")
        os.utime(folder / "Minutes.docx", (later, later))
        library.rename(folder, name="again")
        self.assertEqual((folder / "Minutes (edited).docx").read_bytes(), b"edited")

        self.configure(trash_dir=str(self.home / "trash"))
        self.assertEqual(library.storage()["meetings"][0]["audio"], "Recording.m4a")
        [kept] = Path(library.drop_audio([folder])["trash"]).iterdir()
        self.assertEqual(kept.name, f"{folder.name} Recording.m4a")
        self.assertFalse(library.show(folder)["has_audio"])

    def test_old_chinese_archive_keeps_its_names(self):
        folder = self.meeting()
        before = {f.name for f in folder.iterdir()}
        with patch.dict(os.environ, MEETING_UI_LANG="en"):
            library.rename(folder, name="Renamed")
            self.assertEqual(records.load(folder)["name"], "Renamed")
            # 默认导出的字幕和 Markdown 这时才生成，也用中文名
            self.assertEqual({f.name for f in folder.iterdir()} - before, {"字幕.srt", "会议记录.md"})

    def test_unreadable_file(self):
        bad = self.home / "bad.mp3"
        bad.write_bytes(b"not audio" * 100)
        code, out = self.cli("import", str(bad))
        self.assertEqual((code, out[-1]["type"]), (1, "error"))
        self.assertIn("读不了这个文件", out[-1]["message"])
        self.assertEqual(list(self.home.glob("录制中/*")), [])
        self.assertEqual(list(self.home.glob(".import-*")), [])

    def test_recognise_again(self):
        """换服务重新识别：录音和旧数据留着，没做完时原来的记录一个字都不动。"""
        folder = self.meeting(summary="## 旧纪要\n- [00:00] 旧的")
        changed = {
            "speakers": {"对方": "王经理", "对方 1": "李"},
            "notes": [{"at": 1.0, "text": "记的"}],
            "recording_gaps": {"mic": [[1, 3]]},
        }
        records.save(folder, {**records.load(folder), **changed})
        source = self.speech_file()
        library._to_wav(source, self.home / "talk.wav")
        with wave.open(str(self.home / "talk.wav")) as r:
            sound = np.frombuffer(r.readframes(r.getnframes()), dtype="<i2")
        rec = self.home / "rec"
        rec.mkdir()
        for name, data in (("system.wav", sound), ("mic.wav", np.zeros_like(sound))):
            with wave.open(str(rec / name), "wb") as w:
                w.setparams((1, 2, 16000, 0, "NONE", "NONE"))
                w.writeframes(data.tobytes())
        archive.export_audio(str(rec), str(folder / "录音.m4a"))
        audio, before = (folder / "录音.m4a").read_bytes(), (folder / files.DATA).read_bytes()

        self.server.replies["/audio/transcriptions"] = {"text": "The new price is 30 dollars."}
        self.server.replies["/chat/completions"] = (500, {"error": "down"})
        names = sorted(f.name for f in folder.iterdir())
        code, out = self.cli("redo", str(folder), "--language", "en")
        self.assertEqual(code, 1)
        self.assertIn("原来的记录没有改动", out[-1]["message"])
        self.assertEqual((folder / files.DATA).read_bytes(), before)
        self.assertEqual(sorted(f.name for f in folder.iterdir()), names)

        def chat(sent):
            system = json.loads(sent["body"])["messages"][0]["content"]
            text = (
                "## 新纪要\n- [00:00] 新的" if "会议记录员" in system else '{"t":["新价格 30 美元。"]}'
            )
            return {**chat_reply(text), "usage": {"prompt_tokens": 100, "completion_tokens": 7}}

        self.server.replies["/chat/completions"] = chat
        code, out = self.cli("redo", str(folder), "--language", "en")
        self.assertEqual((code, out[-1].get("folder")), (0, str(folder)), out[-1])
        meeting = records.load(folder)
        self.assertEqual([p["text"] for p in meeting["paragraphs"]], ["The new price is 30 dollars."])
        self.assertEqual((meeting["name"], meeting["speakers"]), ("周会", {"对方": "王经理"}))
        self.assertEqual(meeting["notes"], [{"at": 1.0, "text": "记的"}])
        self.assertEqual(meeting["recording_gaps"], changed["recording_gaps"])
        self.assertIn("麦克风  00:01–00:03", (folder / "全文.txt").read_text(encoding="utf-8"))
        self.assertIn("王经理", (folder / "全文.txt").read_text(encoding="utf-8"))
        self.assertEqual((folder / "录音.m4a").read_bytes(), audio)
        (old,) = folder.glob("会议数据（*重新识别前）.json")
        self.assertEqual(old.read_bytes(), before)
        usage = library.show(folder)["usage"]
        self.assertEqual(list(usage["tokens"].values()), [{"input": 200, "output": 14}])
        (heard,) = usage["audio_seconds"].values()
        self.assertGreater(heard, 1)

        # 刚放好录音就被强制退出：再整理时仍然更新原来那场，不会多出一场一样的
        waiting = set(self.home.glob("录制中/*"))
        move = Path.rename

        def killed(path, target):
            move(path, target)
            raise KeyboardInterrupt

        with patch.object(Path, "rename", killed), self.assertRaises(KeyboardInterrupt):
            library.redo(folder, "en")
        (left,) = set(self.home.glob("录制中/*")) - waiting
        self.assertEqual(pipeline.main(str(left)), 0)
        self.assertEqual([f for f, _ in records.every()], [folder.resolve()])

    def test_import_a_folder(self):
        source = self.home / "录音"
        source.mkdir()
        for name in ("a.m4a", "b.MP3", "说明.txt", ".c.wav"):
            (source / name).write_bytes(b"x")
        seen = []

        def one(file, name, language, listen):
            seen.append(file.name)
            listen("running", "识别 50%")
            if file.name == "b.MP3":
                raise config.UserError("读不了这个文件")
            return f"/存档/{file.stem}", ""

        with patch.object(library, "import_file", one):
            code, out = self.cli("import", str(source), str(self.home / "没有.wav"))
            self.assertEqual(code, 0, out)
            self.assertEqual(seen, ["a.m4a", "b.MP3", "没有.wav"])
            self.assertEqual([r["folder"] for r in out[-1]["results"]], ["/存档/a", "", "/存档/没有"])
            self.assertEqual(out[-1]["results"][1]["error"], "读不了这个文件")
            self.assertEqual((out[0]["message"], out[0]["percent"]), ("第 1 个，共 3 个：识别 50%", 50))
            folder = self.meeting("改过的名字")
            started = dt.datetime.fromtimestamp((source / "a.m4a").stat().st_mtime).astimezone()
            same = {"original": "a.m4a", "started": started.isoformat(timespec="seconds")}
            records.save(folder, {**records.load(folder), **same})
            seen.clear()
            _, out = self.cli("import", str(source))
            self.assertEqual((seen, out[-1]["results"][0]["note"]), (["b.MP3"], "以前导入过，跳过了"))
        empty = self.home / "空的"
        empty.mkdir()
        self.assertEqual(self.cli("import", str(empty))[1][-1]["message"], "这里面没有录音或视频")

    def test_title_from_summary(self):
        cfg = config.load_config()
        for reply, wanted in (("「跟王经理谈报价」\n", "跟王经理谈报价"), ("长" * 80, ""), ("", "")):
            self.server.replies["/chat/completions"] = chat_reply(reply)
            self.assertEqual(translation.title(cfg, "## 纪要"), wanted)


class TestFixes(Case):
    def test_whole_words_and_no_chaining(self):
        fix = fixes.compile_table(
            {"art": "Art", "hear late": "Hearlate", "小明": "晓明", "晓明": "错", "": "x"}
        )
        self.assertEqual(fix("start art, Hear  Late 小明"), "start Art, Hearlate 晓明")
        self.assertEqual(fixes.compile_table({})("原样"), "原样")
        self.assertEqual(fixes.compile_table({"C++": "Cpp"})("用c++写"), "用Cpp写")

    def test_correct_a_meeting_and_remember(self):
        folder = self.meeting(summary="## 讨论了什么\n- [00:00] 价格 20 美元")
        code, out = self.cli("correct", str(folder), "USD", "美金", "--remember")
        self.assertEqual((code, out[-1]["changed"]), (0, 1))
        self.assertIn("20 美金", records.load(folder)["paragraphs"][0]["text"])
        self.assertIn("20 美金", (folder / "全文.txt").read_text(encoding="utf-8"))
        cfg = config.load_config()
        self.assertEqual(cfg["replacements"], {"USD": "美金"})
        self.assertEqual(cfg["chat_base_url"], self.server.url)  # 别的设置没动


class TestAssistant(Case):
    def test_ask_all_cites_real_lines_only(self):
        self.meeting("旧会", day=1)
        self.meeting("新会", day=2)
        text = "报价 20 美元 [1|00:00]，旧的也是 [2|00:00] [1|00:00]，编的 [1|59:59] [9|00:00]"
        self.server.replies["/chat/completions"] = chat_reply(text)
        code, out = self.cli("ask-all", "报价多少")
        self.assertEqual(code, 0, out)
        done = out[-1]
        self.assertEqual(done["answer"].count("[1]"), 2)
        self.assertEqual(done["answer"].count("出处待核实"), 2)
        self.assertEqual(
            [(s["name"], s["start"]) for s in done["sources"]], [("新会", 0.0), ("旧会", 0.0)]
        )
        sent = self.server.json()["messages"][1]["content"]
        self.assertLess(sent.index("# 会议 1：新会"), sent.index("[1|00:00] 对方 1：The price"))

    def test_old_meetings_are_left_out(self):
        self.meeting()
        code, out = self.cli("ask-all", "报价", "--days", "1")
        self.assertEqual((code, out[-1]["message"]), (1, "这段时间没有会议记录"))
        self.assertEqual(self.server.requests, [])

    def test_digest(self):
        self.meeting("第一次", day=1)
        self.meeting("第二次", summary="", day=2)
        self.server.replies["/chat/completions"] = chat_reply("## 做出的决定\n- 定了 [1|00:00]")
        code, out = self.cli("digest", "--days", "40000")
        self.assertEqual((code, out[-1]["sources"][0]["name"]), (0, "第一次"), out)
        sent = self.server.json()["messages"][1]["content"]
        self.assertIn("- [1|00:00] 对方 1 报价", sent)  # 有纪要的用纪要
        self.assertIn("[2|00:00] 对方 1：The price", sent)  # 没有的用原文

    def test_draft_flags_invented_numbers(self):
        folder = self.meeting(summary="## 下一步\n- [ ] 我 3 月 5 日前确认 300 件 [00:31]")
        letter = "Subject: Next steps\n\nDear ___,\nThe price is 20 USD for 300 pieces, 7% off.\n___\n=====\n单价 20 美元"
        self.server.replies["/chat/completions"] = chat_reply(letter)
        code, out = self.cli("draft", str(folder))
        self.assertEqual(
            (code, out[-1]["subject"], out[-1]["meaning"]), (0, "Next steps", "单价 20 美元")
        )
        self.assertTrue(out[-1]["body"].startswith("Dear ___") and "=====" not in out[-1]["body"])
        self.assertEqual(len(out[-1]["check"]), 1)
        self.assertIn("7", out[-1]["check"][0])  # 折扣是编的，20 和 300 都有依据
        self.assertIn("用英语写", self.server.json()["messages"][0]["content"])
        self.server.replies["/chat/completions"] = chat_reply("情况说明\n\n谈定了单价。")
        _, out = self.cli("draft", str(folder), "--kind", "update")
        self.assertEqual((out[-1]["meaning"], out[-1]["check"]), ("", []))
        self.assertNotIn("=====", self.server.json()["messages"][0]["content"])
        self.server.replies["/chat/completions"] = chat_reply("只有一行")
        self.assertEqual(self.cli("draft", str(folder))[0], 1)

    def test_prepare_finds_related_meetings(self):
        self.meeting("王经理 报价", day=1)
        self.meeting("王经理 合同", day=2)
        self.meeting("内部周会", day=3)
        self.server.replies["/chat/completions"] = chat_reply("## 上次谈到哪里\n- 报价 [2|00:00]")
        code, out = self.cli("prepare", "王经理")
        self.assertEqual(
            (code, out[-1]["meetings"], out[-1]["sources"][0]["name"]), (0, 2, "王经理 合同"), out
        )
        sent = self.server.json()["messages"][1]["content"]
        self.assertTrue(sent.startswith("这次会议：王经理\n"))
        self.assertLess(sent.index("王经理 报价"), sent.index("王经理 合同"))  # 按时间先后
        self.assertNotIn("内部周会", sent)
        self.assertEqual(self.cli("prepare", "20 usd")[1][-1]["meetings"], 3)  # 名称里没有就到发言里找
        before = len(self.server.requests)
        self.assertEqual(self.cli("prepare", "没聊过的事")[1][-1]["message"], "以前的会议里没有提到过")
        self.assertEqual(self.cli("prepare", " ")[0], 1)
        self.assertEqual(len(self.server.requests), before)

    def test_suggested_terms_are_in_the_record(self):
        folder = self.meeting()
        meeting = records.load(folder)
        meeting["paragraphs"][0]["text"] = "Acme ships the QX-20 and the qx-20 kit."
        records.save(folder, meeting)
        self.configure(vocabulary="Acme, Demo")
        terms = {"terms": ["ACME", "QX-20", "qx-20", "Invented", "a, b", 7]}
        self.server.replies["/chat/completions"] = chat_reply(json.dumps(terms))
        code, out = self.cli("suggest-terms", str(folder))
        self.assertEqual((code, [x["term"] for x in out[-1]["terms"]]), (0, ["QX-20"]), out)
        self.assertEqual((out[-1]["terms"][0]["count"], out[-1]["terms"][0]["start"]), (1, 0.0))

    def test_guessed_names_need_evidence(self):
        folder = self.meeting()
        meeting = records.load(folder)
        meeting["paragraphs"][0]["text"] = "Hi, this is Maria from sales."
        records.save(folder, meeting)
        names = [
            {"speaker": "对方 1", "name": "Maria", "time": "00:00"},
            {"speaker": "对方 10", "name": "John", "time": "00:03"},  # 记录里没有 John
            {"speaker": "对方 7", "name": "Maria", "time": "00:00"},  # 没有这个发言人
            {"speaker": "我", "name": "Maria", "time": "00:00"},
        ]
        self.server.replies["/chat/completions"] = chat_reply(json.dumps({"names": names}))
        code, out = self.cli("guess-names", str(folder))
        self.assertEqual(code, 0, out)
        [one] = out[-1]["names"]
        self.assertEqual((one["speaker"], one["name"], one["start"]), ("对方 1", "Maria", 0.0))
        self.assertEqual(records.load(folder)["speakers"], {})  # 只建议，不自动改
        library.rename(folder, {"对方 1": "Maria", "对方 10": "李四"})
        before = len(self.server.requests)
        self.assertEqual(self.cli("guess-names", str(folder))[1][-1]["names"], [])
        self.assertEqual(len(self.server.requests), before)  # 都改过名了就不用问

    def test_help_during_a_meeting(self):
        folder = self.home / "录制中" / "now"
        folder.mkdir(parents=True)
        rows = [
            {"start": 0, "end": 2, "text": "long ago", "zh": ""},
            {"start": 900, "end": 902, "text": "Can you confirm?", "zh": "能确认吗？"},
        ]
        body = "\n".join(json.dumps(r) for r in rows) + '\n{"start": 903, "te'  # 最后一行没写完
        (folder / "live.jsonl").write_text(body)
        self.server.replies["/chat/completions"] = chat_reply("他在等你确认。")
        code, out = self.cli("assist", str(folder))
        self.assertEqual((code, out[-1]["answer"]), (0, "他在等你确认。"))
        sent = self.server.json()["messages"][1]["content"]
        self.assertIn("Can you confirm?（能确认吗？）", sent)
        self.assertNotIn("long ago", sent)
        self.cli("assist", str(folder), "--mode", "say", "--text", "可以，下周给")
        self.assertIn("可以，下周给", self.server.json()["messages"][1]["content"])
        self.assertEqual(self.cli("assist", str(folder), "--mode", "say")[0], 1)
        self.assertEqual(self.cli("assist", str(self.home))[1][-1]["message"], "没有正在进行的会议")


class TestStorage(Case):
    def test_audio_goes_to_trash_and_text_stays(self):
        old, new = self.meeting("旧会", day=1), self.meeting("新会", day=2)
        self.configure(trash_dir=str(self.home / "trash"))
        (old / "录音.m4a").write_bytes(b"a" * 100)
        (new / "录音.m4a").write_bytes(b"b" * 300)
        _, out = self.cli("storage")
        self.assertEqual(
            (out[-1]["bytes"], [m["name"] for m in out[-1]["meetings"]]), (400, ["新会", "旧会"])
        )
        self.assertEqual(self.cli("drop-audio")[0], 1)  # 什么都没选，不能当成全部
        self.assertEqual(self.cli("drop-audio", "--older-than", "99999")[1][-1]["folders"], [])
        with self.assertRaises(ValueError):
            library.drop_audio([self.home])  # 只动存档目录里的
        code, out = self.cli("drop-audio", str(old))
        self.assertEqual((code, out[-1]["bytes"]), (0, 100))
        self.assertFalse((old / "录音.m4a").exists())
        self.assertTrue((old / "会议回听.html").exists() and (new / "录音.m4a").exists())
        [kept] = Path(out[-1]["trash"]).iterdir()
        self.assertEqual(kept.read_bytes(), b"a" * 100)
        (old / "录音.m4a").write_bytes(b"c")
        self.cli("drop-audio", "--older-than", "1")  # 两场都是 1 月的
        self.assertEqual(len(list(kept.parent.iterdir())), 3)  # 重名的不盖掉
        self.assertEqual(kept.read_bytes(), b"a" * 100)
        self.assertEqual(self.cli("storage")[1][-1]["meetings"], [])


class TestLeftovers(Case):
    def test_only_abandoned_folders_are_cleared(self):
        folder = self.meeting()
        base = folder.parent
        old = dt.datetime.now().timestamp() - 7200

        def make(name, age=old):
            path = base / name
            path.mkdir()
            (path / "会议数据.json").write_text("{}")
            os.utime(path, (age, age))
            return path

        gone = [make(".meeting-abcd1234"), make(".redo-abcd_234"), make(".import-abcd1234")]
        kept = [make(".meeting-notes"), make("meeting-abcd1234"), make(".meeting-new12345", old + 7000)]
        outside = self.home / "别处"
        outside.mkdir()
        (outside / "重要.txt").write_text("x")
        link = base / ".meeting-link1234"
        link.symlink_to(outside)
        os.utime(link, (old, old), follow_symlinks=False)
        busy = make(".meeting-busy1234")
        code = (
            "import fcntl,os,sys;h=os.open(sys.argv[1],0);fcntl.flock(h,2);print(1,flush=True);input()"
        )
        with subprocess.Popen(
            [sys.executable, "-IB", "-c", code, str(busy)], stdin=subprocess.PIPE, stdout=subprocess.PIPE
        ) as other:
            other.stdout.readline()
            library.rename(folder, name="新名字")  # 随便做一件要写文件的事
            self.assertFalse(any(p.exists() for p in gone))
            self.assertTrue(all((p / "会议数据.json").exists() for p in [*kept, busy]))
            self.assertEqual((outside / "重要.txt").read_text(), "x")
            other.kill()  # 占着的程序死了，锁就松开
        library.rename(folder, name="再改一次")
        self.assertFalse(busy.exists())
        names = {p.name for p in base.iterdir()} - {p.name for p in kept} - {link.name}
        self.assertEqual(names, {folder.name})  # 自己用的也删干净了


class TestTimeZones(Case):
    def test_order_and_days_after_travelling(self):
        """每场会议存的是当时所在地的时间。换了时区以后，先后和天数仍要算对。"""
        now = dt.datetime.now(dt.timezone.utc).replace(microsecond=0)
        shanghai, brazil = (dt.timezone(dt.timedelta(hours=h)) for h in (8, -3))
        early, late = self.meeting("在上海", day=1), self.meeting("在圣保罗", day=2)
        for folder, ago, zone in ((early, 26, shanghai), (late, 22, brazil)):
            started = (now - dt.timedelta(hours=ago)).astimezone(zone).isoformat()
            summary = "## 待办\n- [ ] 发报价"
            records.save(folder, {**records.load(folder), "started": started, "summary": summary})
        self.assertEqual([m["name"] for _, m in records.every()], ["在圣保罗", "在上海"])
        self.assertEqual({t["name"] for t in todos.every(1)}, {"在圣保罗"})
        self.assertEqual([m["name"] for _, m in assistant._recent(1)], ["在圣保罗"])
        self.configure(trash_dir=str(self.home / "trash"))
        for folder in (early, late):
            (folder / "录音.m4a").write_bytes(b"a")
        records.save(late, {**records.load(late), "started": ""})  # 不知道时间的不能当成旧的
        self.assertEqual(library.drop_audio(days=1)["folders"], [str(early)])

    def test_import_is_recognised_in_another_time_zone(self):
        source = self.home / "录音"
        source.mkdir()
        (source / "a.m4a").write_bytes(b"x")
        when = dt.datetime.fromtimestamp(
            int((source / "a.m4a").stat().st_mtime), dt.timezone(dt.timedelta(hours=-3))
        )
        folder = self.meeting("以前的")
        records.save(folder, {**records.load(folder), "original": "a.m4a", "started": when.isoformat()})
        with patch.object(library, "import_file", side_effect=AssertionError("不该再导入")):
            self.assertIn("以前导入过", library.import_many([source])[0]["note"])


class TestChapters(Case):
    def test_only_real_times_in_order(self):
        folder = self.meeting()
        last = records.load(folder)["paragraphs"][-1]["start"]
        stamp = quality.fmt_time(last)
        found = [
            {"time": "00:00", "title": "对方 1 报价"},
            {"time": "59:59", "title": "没有这个时间"},
            {"time": f"[{stamp}]", "title": "数量"},
            {"time": "00:00", "title": "倒着走的"},
        ]
        self.server.replies["/chat/completions"] = chat_reply(json.dumps({"chapters": found}))
        library.rename(folder, {"对方 1": "Alex"})
        code, out = self.cli("chapters", str(folder))
        self.assertEqual(code, 0, out)
        wanted = [{"start": 0.0, "title": "Alex 报价"}, {"start": last, "title": "数量"}]
        self.assertEqual(out[-1]["chapters"], wanted)
        self.assertEqual(library.show(folder)["chapters"], wanted)
        self.assertIn("<h2>话题</h2>", (folder / "会议回听.html").read_text())
        self.assertIn(
            f"## 话题\n\n- [00:00] Alex 报价\n- [{stamp}] 数量",
            exports.render(records.shown(records.load(folder)), "md"),
        )
        self.server.replies["/chat/completions"] = chat_reply('{"chapters": []}')
        self.assertEqual(self.cli("chapters", str(folder))[0], 1)
        self.assertEqual(library.show(folder)["chapters"], wanted)  # 没分出来时原来的还在

    def test_long_meeting_keeps_the_second_half(self):
        folder = self.meeting()
        meeting = records.load(folder)
        meeting["paragraphs"] = [
            {**meeting["paragraphs"][0], "start": i * 5.0, "text": "话" * 200} for i in range(300)
        ]
        records.save(folder, meeting)
        self.server.replies["/chat/completions"] = chat_reply(
            '{"chapters": [{"time": "00:00", "title": "全部"}]}'
        )
        with patch.object(assistant, "LIMIT", 20000):
            assistant.chapters(folder)
        sent = self.server.json()["messages"][1]["content"]
        self.assertLess(len(sent), 24000)
        self.assertIn("[24:55]", sent)


class TestPending(unittest.TestCase):
    def test_only_the_finished_part_is_cleared(self):
        for note, left in (
            ("待补：纪要", ""),
            ("待补：翻译、纪要；我有 2 分钟没认出字", "待补：翻译；我有 2 分钟没认出字"),
            ("待补：纪要；其他", "其他"),
            ("我有 2 分钟没认出字", "我有 2 分钟没认出字"),
            ("", ""),
        ):
            self.assertEqual(library._settled(note, "纪要"), left)


class TestNotes(Case):
    def test_reads_only_whole_lines(self):
        good = [{"at": 31.5, "text": " 要问\n交期 "}, {"at": 2, "text": ""}]
        bad = [
            '{"at": NaN, "text": "x"}',
            '{"at": -1, "text": "x"}',
            '{"text": "x"}',
            "[]",
            '{"at": 3, "te',
        ]
        raw = "\n".join([json.dumps(x) for x in good] + bad)
        (self.home / notes.FILE).write_text(raw)
        found = notes.read(self.home)
        self.assertEqual(found, [{"at": 2.0, "text": ""}, {"at": 31.5, "text": "要问 交期"}])
        self.assertEqual(notes.read(self.home / "没有"), [])

    def test_notes_reach_summary_and_files(self):
        folder = self.meeting()
        meeting = records.load(folder)
        meeting["notes"] = [{"at": 2.0, "text": ""}, {"at": 32.9, "text": "<要问>交期"}]
        archive.rewrite(folder, meeting)
        last = meeting["paragraphs"][-1]
        shown = library.show(folder)["notes"]
        self.assertEqual(
            [(n["start"], n["text"]) for n in shown], [(0.0, ""), (last["start"], "<要问>交期")]
        )
        self.assertEqual(shown[0]["quote"], meeting["paragraphs"][0]["zh"])  # 只标了重点的，带上那句话
        page = (folder / "会议回听.html").read_text()
        self.assertIn("<h2>我的笔记</h2>", page)
        self.assertIn("&lt;要问&gt;交期", page)
        self.assertIn(
            "## 我的笔记\n\n- [00:00] ★ ", exports.render(records.shown(records.load(folder)), "md")
        )
        [hit] = records.search("交期")
        self.assertEqual((hit["where"], hit["start"]), ("note", last["start"]))
        self.server.replies["/chat/completions"] = chat_reply("## 讨论了什么\n- 报价 [00:00]")
        library.summarize(folder)
        system, user = (m["content"] for m in self.server.json()["messages"])
        self.assertIn("用户记了", system)
        first, rest = user.split("（用户标了重点）")
        self.assertIn("The price is 20 USD.", first)
        self.assertTrue(rest.rstrip().endswith("（用户记了：<要问>交期）"))
        self.assertEqual(len(records.load(folder)["notes"]), 2)  # 重写纪要后还在

    def test_no_notes_no_extra_words(self):
        folder = self.meeting()
        self.server.replies["/chat/completions"] = chat_reply("## 讨论了什么\n- 报价 [00:00]")
        library.summarize(folder)
        self.assertNotIn("用户记了", self.server.json()["messages"][0]["content"])
        self.assertNotIn("我的笔记", (folder / "会议回听.html").read_text())

    def test_talk_time(self):
        folder = self.meeting()
        talk = library.show(folder)["talk"]
        self.assertAlmostEqual(sum(x["share"] for x in talk), 1, places=2)
        self.assertEqual(talk, sorted(talk, key=lambda x: -x["seconds"]))
        library.rename(folder, {"对方 1": "Maria", "对方 10": "Maria"})  # 改成同一个人就合在一起算
        merged = {x["speaker"]: x["seconds"] for x in library.show(folder)["talk"]}
        theirs = sum(x["seconds"] for x in talk if x["speaker"] != "我")
        self.assertAlmostEqual(merged["Maria"], theirs, places=1)
        self.assertEqual(records.talk({**records.load(folder), "version": 0}), [])


class TestTodos(Case):
    BOXES = (
        "## 讨论\n- [00:00] 对方 1 报价\n## 接下来要做的事\n"
        "- [ ] 对方 1 周五前发报价 [00:00]\n- [x] 我确认数量 [00:31]\n- [ ] 我确认数量 [00:31]"
    )

    def test_collect_and_mark(self):
        folder = self.meeting(summary=self.BOXES)
        library.rename(folder, {"对方 1": "Alex"})
        items = library.show(folder)["todos"]
        self.assertEqual(
            [(x["text"], x["done"], x["time"]) for x in items],
            [("Alex 周五前发报价", False, 0.0), ("我确认数量", True, 31.0), ("我确认数量", False, 31.0)],
        )
        self.assertEqual(len({x["id"] for x in items}), 3)
        code, out = self.cli("todo-done", str(folder), items[0]["id"], items[2]["id"])
        self.assertEqual((code, [x["done"] for x in out[-1]["todos"]]), (0, [True] * 3))
        self.assertIn("- [x] 对方 1 周五前发报价 [00:00]", records.load(folder)["summary"])
        self.assertIn("☑ Alex 周五前发报价", (folder / "会议回听.html").read_text())
        self.assertEqual(self.cli("todos")[1][-1]["todos"], [])
        self.assertEqual(len(self.cli("todos", "--all")[1][-1]["todos"]), 3)
        self.cli("todo-done", str(folder), items[0]["id"], "--undo")
        [left] = self.cli("todos")[1][-1]["todos"]
        self.assertEqual((left["text"], left["name"]), ("Alex 周五前发报价", "周会"))
        before = records.load(folder)
        self.assertEqual(self.cli("todo-done", str(folder), items[1]["id"], "没有这条")[0], 1)
        self.assertEqual(records.load(folder), before)
        self.assertEqual(self.cli("todos", "--days", "3")[1][-1]["todos"], [])  # 1 月的会不在最近 3 天

    def test_old_summary_without_boxes(self):
        folder = self.meeting(
            summary="## 讨论\n- 报价\n## 行动项（负责人）\n- 发合同 [00:31]\n## 风险\n- 交期"
        )
        [item] = library.show(folder)["todos"]
        self.assertEqual((item["text"], item["done"]), ("发合同", False))
        self.cli("todo-done", str(folder), item["id"])
        self.assertIn(
            "## 行动项（负责人）\n- [x] 发合同 [00:31]\n## 风险", records.load(folder)["summary"]
        )

    def test_marking_one_keeps_the_rest(self):
        old = "## 接下来要做的事\n- 发合同 [00:31]\n  - 附上报价\n- 约下次会\n## 风险\n- 交期"
        folder = self.meeting(summary=old)
        first = library.show(folder)["todos"][0]["id"]
        left = todos.mark(folder, [first])
        self.assertEqual(
            [(x["text"], x["done"]) for x in left],
            [("发合同", True), ("附上报价", False), ("约下次会", False)],
        )
        summary = records.load(folder)["summary"]
        self.assertIn("\n  - [ ] 附上报价\n- [ ] 约下次会\n## 风险\n- 交期", summary)
        self.assertEqual([x["done"] for x in todos.mark(folder, [first], done=False)], [False] * 3)

    def test_two_edits_at_once(self):
        folder = self.meeting(summary=self.BOXES)
        ids = [x["id"] for x in library.show(folder)["todos"]]
        jobs = [
            lambda: todos.mark(folder, ids[:1]),
            lambda: todos.mark(folder, ids[2:]),
            lambda: library.rename(folder, name="新名字"),
            lambda: library.correct(folder, "报价", "价格"),
        ]
        with ThreadPoolExecutor(4) as pool:
            [f.result() for f in [pool.submit(job) for job in jobs[:3]]]
        jobs[3]()
        meeting = records.load(folder)
        self.assertEqual((meeting["name"], meeting["summary"].count("- [x]")), ("新名字", 3))
        self.assertIn("周五前发价格", meeting["summary"])

    def test_rename_while_summary_is_written(self):
        folder = self.meeting()

        def reply(_):
            library.rename(folder, name="改过的名字")
            return chat_reply("## 下一步\n- [ ] 发报价 [00:00]")

        self.server.replies["/chat/completions"] = reply
        library.summarize(folder)
        meeting = records.load(folder)
        self.assertEqual((meeting["name"], len(todos.of(meeting))), ("改过的名字", 1))


class TestPush(Case):
    SUMMARY = "## 讨论\n- <at id=all></at> 报价 & 交期 [00:00]\n## 下一步\n- [ ] 发合同 [00:31]"

    def push(self, target, address="/hook?token=t0ken", summary=SUMMARY, **env):
        url = address if "://" in address else self.server.url + address
        with patch.dict(os.environ, {f"HEARLATE_PUSH_{target.upper()}": url, **env}):
            code, out = self.cli("push", str(self.meeting(summary=summary)), "--to", target)
        return code, out[-1]

    def test_feishu(self):
        self.server.replies["/hook"] = {"code": 0, "msg": "success"}
        with patch.object(push.time, "time", return_value=1599360473.5):
            self.assertEqual(self.push("feishu", HEARLATE_PUSH_FEISHU_SECRET="demo")[1]["sent"], 1)
        body = self.server.json()
        # 用飞书文档里的算法另算一遍
        sign = hmac.new(b"1599360473\ndemo", digestmod=hashlib.sha256).digest()
        self.assertEqual(
            (body["timestamp"], body["sign"]), ("1599360473", base64.b64encode(sign).decode())
        )
        self.assertEqual(body["card"]["header"]["title"]["content"], "周会 会议纪要")
        text = body["card"]["body"]["elements"][0]["content"]
        self.assertIn("**下一步**\n- ☐ 发合同", text)
        self.assertNotIn("<at", text)  # 会议里的字不能变成 @所有人
        self.assertNotIn("[00:", text)
        self.server.replies["/hook"] = {"code": 19024, "msg": "Key Words Not Found"}
        code, out = self.push("feishu")
        self.assertEqual((code, "会议纪要" in out["message"]), (1, True))
        self.assertNotIn("sign", self.server.json())

    def test_dingtalk_signs_the_address(self):
        self.server.replies["/hook"] = {"errcode": 0, "errmsg": "ok"}
        with patch.object(push.time, "time", return_value=1700000000.123):
            self.push("dingtalk", HEARLATE_PUSH_DINGTALK_SECRET="SECdemo")
        query = dict(parse_qsl(self.server.requests[-1]["query"]))
        sign = hmac.new(b"SECdemo", b"1700000000123\nSECdemo", hashlib.sha256).digest()
        self.assertEqual(
            query,
            {"token": "t0ken", "timestamp": "1700000000123", "sign": base64.b64encode(sign).decode()},
        )
        self.assertEqual(self.server.json()["markdown"]["title"], "周会 会议纪要")

    def test_long_summary_is_split(self):
        self.server.replies["/hook"] = {"errcode": 0}
        lines = [f"- 第 {i} 条，" + "内容" * 40 for i in range(60)]
        code, out = self.push("wecom", summary="## 讨论\n" + "\n".join(lines))
        sent = [json.loads(r["body"])["markdown"]["content"] for r in self.server.requests]
        self.assertEqual((code, out["sent"]), (0, len(sent)))
        self.assertTrue(len(sent) > 2 and all(len(x.encode()) <= 4096 for x in sent))
        self.assertTrue(all(line in "\n".join(sent) for line in lines))
        self.assertEqual("".join(push.split("一" * 3000, 4096)), "一" * 3000)
        self.server.replies["/hook"] = [{"errcode": 0}, {"errcode": 45009}]
        code, out = self.push("wecom", summary="## 讨论\n" + "\n".join(lines))
        self.assertIn("只发出去前 1 条", out["message"])

    def test_slack_and_webhook(self):
        self.server.replies["/hook"] = "ok"
        self.push("slack")
        text = self.server.json()["text"]
        self.assertIn("*下一步*", text)
        self.assertIn("&lt;at id=all&gt;&lt;/at&gt; 报价 &amp; 交期", text)
        self.push("webhook")
        body = self.server.json()
        self.assertEqual((body["name"], body["todos"][0]["text"]), ("周会", "发合同"))
        self.assertNotIn("The price", json.dumps(body))  # 只发纪要，不发逐字记录

    def test_wrong_addresses_never_leak(self):
        for address in (
            "http://open.feishu.cn/x",
            "https://example.com/x?token=t0ken",
            "https://a@open.feishu.cn/",
        ):
            self.assertEqual(self.push("feishu", address)[0], 1)
        self.assertEqual(self.push("feishu", "")[0], 1)  # 地址指到根路径，假服务器回 404
        self.server.close()
        code, out = self.push("feishu")
        self.assertIn("不确定有没有发出去", out["message"])
        written = "".join(f.read_text() for f in (self.home / "Logs").glob("*.log"))
        self.assertNotIn("t0ken", written + json.dumps(out))
        with patch.object(cloud, "keychain_key", return_value=""):
            self.assertIn(
                "还没填飞书", self.cli("push", str(self.meeting()), "--to", "feishu")[1][-1]["message"]
            )
            self.assertFalse(any(t["ready"] for t in self.cli("push-targets")[1][-1]["targets"]))


class TestMCP(Case):
    def ask(self, method, meta=True, **params):
        if meta:
            params["_meta"] = {mcp.VERSION_KEY: "2026-07-28"}
        return mcp.respond({"jsonrpc": "2.0", "id": 7, "method": method, "params": params})

    def call(self, name, **arguments):
        result = self.ask("tools/call", name=name, arguments=arguments)["result"]
        return result["content"][0]["text"], result["isError"]

    def test_both_protocol_generations(self):
        found = self.ask("server/discover")["result"]
        self.assertEqual((found["supportedVersions"], found["resultType"]), (["2026-07-28"], "complete"))
        old = self.ask("initialize", meta=False, protocolVersion="2025-06-18")["result"]
        self.assertEqual(old["protocolVersion"], "2025-06-18")
        newer = self.ask("initialize", meta=False, protocolVersion="2099-01-01")["result"]
        self.assertEqual(newer["protocolVersion"], "2025-11-25")
        self.assertIsNone(mcp.respond({"jsonrpc": "2.0", "method": "notifications/initialized"}))
        bad = mcp.respond(
            {"id": 1, "method": "tools/list", "params": {"_meta": {mcp.VERSION_KEY: "1900-01-01"}}}
        )
        self.assertEqual(bad["error"]["code"], -32022)
        self.assertEqual(self.ask("resources/list")["error"]["code"], -32601)
        self.assertEqual(self.ask("tools/call", name="rm")["error"]["code"], -32602)

    def test_notes_and_topics(self):
        folder = self.meeting()
        meeting = records.load(folder)
        start = meeting["paragraphs"][-1]["start"]
        meeting["chapters"] = [{"start": start, "title": "清关文件"}]
        meeting["notes"] = [{"at": start, "text": "问保险"}]
        records.save(folder, meeting)
        stamp = quality.fmt_time(start)
        self.assertIn(f"- [{stamp}] 话题：清关文件", self.call("search_meetings", query="清关")[0])
        self.assertIn("] 用户自己记的：问保险", self.call("search_meetings", query="保险")[0])
        text, _ = self.call("read_meeting", meeting=folder.name)
        self.assertIn(f"## 话题\n- [{stamp}] 清关文件\n\n## 用户自己记的\n- ", text)

    def test_tools(self):
        folder = self.meeting()
        self.meeting("月会", summary="", day=5)
        text, _ = self.call("list_meetings")
        self.assertLess(text.index("月会"), text.index("周会"))
        self.assertNotIn(str(self.home), text)  # 不把本机路径给对方
        self.assertNotIn("月会", self.call("list_meetings", until="2026-01-02")[0])
        self.assertIn(f"编号：{folder.name}", self.call("search_meetings", query="usd price")[0])
        self.assertIn("报价", self.call("read_meeting", meeting=folder.name)[0])
        self.assertIn("没有未完成", self.call("list_todos")[0])
        self.meeting("评审", summary="## 下一步\n- [ ] 发合同 [00:31]", day=6)
        self.assertIn("- 发合同 [00:31]", self.call("list_todos")[0])
        self.assertIn("没有未完成", self.call("list_todos", days=2)[0])
        self.assertIn(
            "[00:31] 我：好的。", self.call("read_meeting", meeting=folder.name, part="transcript")[0]
        )
        with patch.object(mcp, "PAGE", 30):
            first, _ = self.call("read_meeting", meeting=folder.name, part="transcript")
            self.assertIn("from_time=00:03", first)
        for bad in ({"meeting": "../x"}, {"meeting": "没有"}, {}, {"meeting": folder.name, "part": "x"}):
            self.assertTrue(self.call("read_meeting", **bad)[1], bad)
        self.assertTrue(self.call("list_meetings", limit=0)[1])

    def test_over_a_pipe(self):
        lines = [
            {"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
            {"method": "notifications/cancelled"},
        ]
        done = subprocess.run(
            [sys.executable, "-IB", str(ROOT / "hearlate.py"), "mcp"],
            input="\n".join(map(json.dumps, lines)) + "\nnot json\n",
            capture_output=True,
            text=True,
            check=True,
            timeout=30,
        )
        replies = [json.loads(line) for line in done.stdout.splitlines()]
        self.assertEqual([t["name"] for t in replies[0]["result"]["tools"]], list(mcp.CALLS))
        self.assertEqual((len(replies), replies[1]["error"]["code"]), (2, -32700))


if __name__ == "__main__":
    unittest.main()
