"""免费路线的谷歌翻译和 Hy-MT3，以及本机翻译的安装。服务、模型和下载地址都用假的代替。"""

import hashlib
import http.server
import io
import json
import os
import subprocess
import sys
import tarfile
import tempfile
import threading
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import parse_qs

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "tests")]

from fake_server import FakeServer  # noqa: E402

import install_local  # noqa: E402
from meeting_translate import (  # noqa: E402
    cloud,
    config,
    library,
    machine,
    pipeline,
    providers,
    quality,
    translation,
)

# 代替 llama-server：核对口令，把提示词最后一行大写后返回
FAKE_MODEL = f"""#!{sys.executable} -IB
import http.server, json, os, sys
args = sys.argv[1:]
class H(http.server.BaseHTTPRequestHandler):
    def reply(self, code, data):
        raw = json.dumps(data).encode()
        self.send_response(code); self.send_header("Content-Length", str(len(raw))); self.end_headers(); self.wfile.write(raw)
    def do_GET(self): self.reply(200, {{}})
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.headers["Authorization"] != "Bearer " + os.environ["LLAMA_API_KEY"]: return self.reply(401, {{}})
        text = body["messages"][0]["content"]
        with open(os.path.join(os.environ["MEETING_HOME"], "seen"), "a") as f: f.write(json.dumps([os.getpid(), args, text]) + "\\n")
        self.reply(200, {{"choices": [{{"message": {{"content": text.split("\\n")[-1].upper()}}, "finish_reason": "stop"}}]}})
    def log_message(self, *a): pass
http.server.ThreadingHTTPServer(("127.0.0.1", int(args[args.index("--port") + 1])), H).serve_forever()
"""


def google(sent):
    """每行前面加「译」。"""
    lines = parse_qs(sent["body"].decode())["q"][0].split("\n")
    return [
        [["译" + line + ("\n" if i < len(lines) - 1 else ""), line] for i, line in enumerate(lines)],
        None,
        "en",
    ]


def alive(pid):
    state = subprocess.run(
        ["ps", "-o", "stat=", "-p", str(pid)], check=False, capture_output=True, text=True
    ).stdout
    return bool(state.strip()) and not state.startswith("Z")


class Case(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.home = Path(home.name).resolve()
        self.server = FakeServer()
        self.addCleanup(self.server.close)
        self.server.replies["/t"] = google
        presets = {"google": {**providers.TRANSLATORS["google"], "base_url": self.server.url + "/t"}}
        env = {"MEETING_HOME": str(self.home), "MEETING_UI_LANG": "zh-Hans", "GROQ_API_KEY": "test-key"}
        env.update(MEETING_OUTPUT_DIR="", MEETING_LOG_DIR="")
        for patcher in (
            patch.dict(os.environ, env),
            patch.object(cloud.time, "sleep", Mock()),
            patch.dict(providers.TRANSLATORS, presets),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def cfg(self, translator="google", **values):
        base = {**config.DEFAULT_CONFIG, "service_route": "free", "free_translator": translator}
        # 用户以前设过的云端服务：免费路线不能用它们
        base.update(chat_provider="groq", chat_base_url=self.server.url, fallback_provider="groq")
        return {**base, "language": "en", **values}

    def translate(self, texts, **values):
        return [r["text"] for r in machine.translate(self.cfg(**values), texts)]

    def install_fake_model(self):
        server = machine.folder() / machine.PRESET["server"]
        server.parent.mkdir(parents=True)
        server.write_text(FAKE_MODEL)
        server.chmod(0o755)
        (machine.folder() / machine.PRESET["weights"]).write_bytes(b"x")
        self.addCleanup(machine._server.stop)


class TestGoogle(Case):
    def test_text_is_sent_in_the_body(self):
        self.assertEqual(
            self.translate(["a & b", "c\nd"], target_language="zh-Hant"), ["译a & b", "译c d"]
        )
        (sent,) = self.server.requests
        self.assertEqual((sent["method"], sent["query"]), ("POST", "client=gtx&sl=en&tl=zh-TW&dt=t"))
        self.assertEqual(parse_qs(sent["body"].decode()), {"q": ["a & b\nc d"]})

    def test_lines_that_do_not_match_are_sent_one_by_one(self):
        self.server.replies["/t"] = lambda sent: [[["一行", ""]]]
        self.assertEqual(self.translate(["a", "b"]), ["一行", "一行"])
        self.assertEqual(len(self.server.requests), 3)

    def test_numbers_are_hidden(self):
        self.assertEqual(self.translate(["打 13800138000"], hide_numbers=True), ["译打 13800138000"])
        self.assertNotIn(b"13800138000", self.server.requests[0]["body"])

    def test_long_meetings_are_split(self):
        self.assertEqual(len(self.translate(["x" * 1500] * 5)), 5)
        self.assertEqual(len(self.server.requests), 3)

    def test_limited_then_ok(self):
        self.server.replies["/t"] = [(429, {}), google]
        self.assertEqual(self.translate(["a"]), ["译a"])
        self.server.replies["/t"] = [[["", ""]]]
        with self.assertRaises(ValueError):
            self.translate(["a"])

    def test_check(self):
        self.assertIn("谷歌翻译", library.check("translator", "google")["message"])
        self.server.replies["/t"] = (429, {})
        with self.assertRaisesRegex(config.UserError, "太频繁"):
            library.check("translator", "google")
        with self.assertRaisesRegex(config.UserError, "没有这个服务商"):
            library.check("translator", "deepseek")

    def test_not_offered_next_to_services_that_need_a_key(self):
        for name in providers.TRANSLATORS:
            self.assertNotIn(name, providers.CHAT)


class TestMeeting(Case):
    PARAS = [{"speaker": "对方", "text": f"Line {i}", "start": i, "end": i + 1} for i in range(30)]

    def organize(self, **values):
        cfg = self.cfg(target_language="zh-Hans", **values)
        paras = [dict(p) for p in self.PARAS]
        meta = {"name": "Demo", "date_text": "2026-01-01 09:00", "notes": [], "language": "en"}
        summary, problems, reason = pipeline.prepare_text(
            cfg, meta, paras, 30, Mock(), self.home / "transcript.json"
        )
        return paras, summary, problems, reason

    def test_translates_without_minutes(self):
        paras, summary, problems, _ = self.organize()
        self.assertEqual((summary, problems), ("", []))
        self.assertEqual([p["zh"] for p in paras], [f"译Line {i}" for i in range(30)])
        self.assertEqual({p["mt"] for p in paras}, {"google"})
        self.assertEqual({r["path"] for r in self.server.requests}, {"/t"})

    def test_failure_stops_and_can_be_retried(self):
        self.server.replies["/t"] = (429, {})
        with patch.object(translation, "log", Mock()):
            paras, _, problems, _ = self.organize()
        self.assertEqual(problems, ["翻译"])
        self.assertTrue(all(p["translation_failed"] for p in paras))
        self.assertEqual({r["path"] for r in self.server.requests}, {"/t"})  # 不改发给云端服务
        self.assertEqual(len(self.server.requests), 3)  # 第一批试 3 次，后面的不再发
        self.server.replies["/t"] = google
        self.assertEqual(self.organize()[2], [])

    def test_missing_model_says_what_to_do(self):
        with patch.object(pipeline, "log", Mock()):
            _, _, problems, reason = self.organize(free_translator="hymt")
        self.assertEqual(problems, ["翻译"])
        self.assertIn("先在设置里安装", reason)
        self.assertFalse(self.server.requests)

    def test_each_translator_keeps_its_own_progress(self):
        pipeline.Translated(self.cfg("google"), self.home).save({"k": "谷歌的"})
        self.assertEqual(pipeline.Translated(self.cfg("google"), self.home).known, {"k": "谷歌的"})
        for name in ("apple", "hymt"):
            self.assertEqual(pipeline.Translated(self.cfg(name), self.home).known, {})

    def test_suspicious_lines_are_flagged_for_every_translator(self):
        for name in providers.TRANSLATORS:
            paragraph = {"text": "Pay five percent off.", "zh": "付款打五折。", "mt": name}
            self.assertTrue(quality.warnings(paragraph, "zh-Hans", "en"), name)

    def test_cloud_services_are_blocked(self):
        for name in providers.TRANSLATORS:
            with self.subTest(name), self.assertRaisesRegex(cloud.PermanentError, "免费路线"):
                cloud.chat(self.cfg(name), "summary", [{"role": "user", "content": "hi"}])
        self.assertFalse(self.server.requests)


class TestLocalModel(Case):
    def seen(self):
        return [json.loads(line) for line in (self.home / "seen").read_text().splitlines()]

    def gone(self, pid):
        for _ in range(100):
            if not alive(pid):
                return True
            threading.Event().wait(0.05)
        return False

    def test_starts_once_and_quits(self):
        with self.assertRaisesRegex(cloud.PermanentError, "先在设置里安装"):
            self.translate(["a"], translator="hymt")
        self.install_fake_model()
        self.assertEqual(
            self.translate(["hello", "bye"], translator="hymt", target_language="es"), ["HELLO", "BYE"]
        )
        self.assertEqual(self.translate(["hi"], translator="hymt", target_language="zh-Hant"), ["HI"])
        seen = self.seen()
        self.assertEqual(len({pid for pid, _, _ in seen}), 1)
        args = seen[0][1]
        self.assertEqual(args[args.index("--host") + 1], "127.0.0.1")
        self.assertIn("--offline", args)
        self.assertNotIn(machine._server.key, " ".join(args))
        self.assertTrue(seen[0][2].startswith("Translate the following text into Spanish."), seen[0][2])
        self.assertTrue(seen[2][2].startswith("将以下文本翻译为繁体中文，"), seen[2][2])
        machine._server.stop()
        self.assertTrue(self.gone(seen[0][0]))

    def test_model_quits_when_the_app_is_killed(self):
        self.install_fake_model()
        code = (
            f"import sys; sys.path.insert(0, {str(ROOT)!r}); from meeting_translate import machine\n"
            "c = {'service_route': 'free', 'free_translator': 'hymt', 'target_language': 'es'}\n"
            "machine.translate(c, ['a']); import os; os.kill(os.getpid(), 9)"
        )
        subprocess.run([sys.executable, "-IBc", code], check=False, timeout=60)
        self.assertTrue(self.gone(self.seen()[0][0]))

    def test_model_that_does_not_load(self):
        self.install_fake_model()
        (machine.folder() / machine.PRESET["server"]).write_text("#!/bin/sh\nexit 1\n")
        with self.assertRaisesRegex(cloud.PermanentError, "没能启动"):
            self.translate(["a"], translator="hymt")


class TestInstall(Case):
    """真的走一遍 HTTP 下载，支持断点续传。"""

    def setUp(self):
        super().setUp()
        pack = io.BytesIO()
        with tarfile.open(fileobj=pack, mode="w:gz") as archive:
            entry = tarfile.TarInfo(machine.PRESET["server"])
            entry.size, entry.mode = len(FAKE_MODEL.encode()), 0o755
            archive.addfile(entry, io.BytesIO(FAKE_MODEL.encode()))
        self.files = files = {"/r": pack.getvalue(), "/w": bytes(range(256)) * 40}
        self.ranges = ranges = []

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_GET(self):
                data, start = files[self.path], self.headers.get("Range")
                ranges.append((self.path, start))
                at = int(start[6:-1]) if start else 0
                full = at >= len(data)
                self.send_response(416 if full else 206 if start else 200)
                self.send_header("Content-Length", str(max(0, len(data) - at)))
                self.end_headers()
                self.wfile.write(data[at:])

            def log_message(self, *args):
                pass

        host = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        threading.Thread(target=host.serve_forever, args=(0.01,), daemon=True).start()
        self.addCleanup(host.server_close)
        self.addCleanup(host.shutdown)
        self.addCleanup(machine._server.stop)
        url = f"http://127.0.0.1:{host.server_port}"
        sources = [(url + path, hashlib.sha256(data).hexdigest()) for path, data in files.items()]
        self.said = []
        for patcher in (
            patch.multiple(install_local, RUNTIME=sources[0], WEIGHTS=sources[1]),
            patch.object(
                install_local, "say", lambda text, state="running": self.said.append((state, text))
            ),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)
        self.downloads = machine.folder() / ".downloads"

    def install(self):
        return install_local.main(["--translator"]), self.said[-1]

    def test_resume_and_finish(self):
        self.downloads.mkdir(parents=True)
        part = self.downloads / machine.PRESET["weights"]
        part.write_bytes(self.files["/w"][:1000])
        self.assertEqual(self.install(), (0, ("done", "本机翻译已装好")))
        self.assertIn(("/w", "bytes=1000-"), self.ranges)
        self.assertTrue(machine.installed())
        self.assertFalse(self.downloads.exists())

    def test_wrong_content_is_thrown_away(self):
        self.downloads.mkdir(parents=True)
        part = self.downloads / machine.PRESET["weights"]
        part.write_bytes(b"?" * len(self.files["/w"]))
        code, (state, _) = self.install()
        self.assertEqual((code, state, part.exists(), machine.installed()), (1, "failed", False, False))
        self.assertEqual(self.install()[0], 0)

    def test_model_that_cannot_run_is_not_installed(self):
        with patch.object(machine, "translate", side_effect=cloud.PermanentError("内存不够")):
            code, said = self.install()
        self.assertEqual((code, said), (1, ("failed", "没装成：内存不够")))
        self.assertFalse(machine.installed())
        before = len(self.ranges)
        self.assertEqual(self.install()[0], 0)
        self.assertEqual(len(self.ranges), before)  # 重试时不重新下载


if __name__ == "__main__":
    unittest.main()
