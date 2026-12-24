"""实时识别进程：按句上传、拒绝和断线时的表现。语音用合成的声调代替，云端是本机假服务器。"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tests"))

from fake_server import FakeServer  # noqa: E402

from meeting_translate import live  # noqa: E402

SR = 16000


def tone(seconds):
    return (np.sin(np.arange(int(seconds * SR)) * 0.2) * 0.2).astype("<f4")


def quiet(seconds):
    return np.full(int(seconds * SR), 0.0003, dtype="<f4")


class CloudWorker(unittest.TestCase):
    def setUp(self):
        self.server = FakeServer()
        self.addCleanup(self.server.close)
        self.home = tempfile.TemporaryDirectory()
        self.addCleanup(self.home.cleanup)
        settings = {
            "live_asr": "custom",
            "stt_base_url": self.server.url,
            "stt_live_model": "demo-model",
        }
        Path(self.home.name, "config.json").write_text(json.dumps(settings))

    def run_worker(self, audio, *args):
        env = {**os.environ, "MEETING_HOME": self.home.name, "HEARLATE_SPEECH_API_KEY": "test-key"}
        env["MEETING_VOCAB"] = "Demo"
        done = subprocess.run(
            [sys.executable, "-IB", str(ROOT / "live_worker.py"), "en", *args],
            input=audio.tobytes(),
            capture_output=True,
            env=env,
            timeout=30,
            check=False,
        )
        return done.returncode, [json.loads(line) for line in done.stdout.splitlines()]

    def test_sentences_are_uploaded_one_by_one(self):
        texts = iter(["first", "second", ""])
        self.server.replies["/audio/transcriptions"] = lambda _: {
            "segments": [{"start": 0, "end": 1, "text": t}] if (t := next(texts)) else [],
            "text": t,
        }
        # 一次全部送到，相当于换来源后的补听：仍然要按停顿分成三句
        audio = np.concatenate([quiet(1), tone(1.5), quiet(1), tone(1), quiet(1), tone(1), quiet(1)])
        code, events = self.run_worker(audio, "--cloud")
        self.assertEqual(code, 0)
        self.assertEqual([e["t"] for e in events], ["ready", "final", "final", "drop"])
        self.assertEqual([e["text"] for e in events[1:3]], ["first", "second"])
        self.assertAlmostEqual(events[1]["start"], 0.7, delta=0.3)
        self.assertAlmostEqual(events[2]["end"], 4.7, delta=0.3)
        body = self.server.requests[0]["body"]
        self.assertIn(b"demo-model", body)
        self.assertIn(b"Demo", body)

    def test_long_speech_is_cut(self):
        self.server.replies["/audio/transcriptions"] = {
            "segments": [{"start": 0, "end": 1, "text": "x"}],
            "text": "x",
        }
        code, events = self.run_worker(np.concatenate([quiet(1), tone(20), quiet(1)]), "--cloud")
        finals = [e for e in events if e["t"] == "final"]
        self.assertEqual(code, 0)
        self.assertGreaterEqual(len(finals), 3)
        self.assertTrue(all(e["end"] - e["start"] <= 8.8 for e in finals), finals)
        for before, after in zip(finals, finals[1:], strict=False):
            self.assertAlmostEqual(before["end"], after["start"], delta=0.05)

    def test_refused_key_is_reported(self):
        self.server.replies["/audio/transcriptions"] = (401, {})
        code, events = self.run_worker(np.concatenate([quiet(1), tone(1), quiet(1)]), "--cloud")
        self.assertNotEqual(code, 0)
        self.assertEqual(events[-1], {"t": "refused", "status": 401})

    def test_server_trouble_exits_without_losing_the_sentence(self):
        # 退出后由应用把没认的声音重送给别的来源，所以不能输出 final 或 drop
        self.server.replies["/audio/transcriptions"] = (500, {})
        code, events = self.run_worker(np.concatenate([quiet(1), tone(1), quiet(1)]), "--cloud")
        self.assertNotEqual(code, 0)
        self.assertEqual([e["t"] for e in events], ["ready"])


class LocalWorker(unittest.TestCase):
    """本机识别每认一次要将近一秒，所以刚停下就先认整句，确认说完时直接用，不再认第二遍。"""

    def listen(self, *parts):
        """每次送 0.1 秒，像开会时一样。返回事件和每次拿去认的声音长度。"""
        audio, heard = np.concatenate(parts), []
        chunks = [([audio[i : i + 1600]], False) for i in range(0, len(audio), 1600)]
        feed = Mock()
        feed.take.side_effect = chunks + [([], True)] * 9

        def whisper(seg, *_, **settings):
            heard.append((round(len(seg) / SR, 1), settings.get("fast", False)))
            return [{"start": 0, "end": 1, "text": f"heard {len(heard)}"}]

        with (
            tempfile.TemporaryDirectory() as home,
            patch.dict(os.environ, {"MEETING_HOME": home, "MEETING_LOG_DIR": ""}),
            patch.object(live, "Feed", return_value=feed),
            patch.object(live, "emit") as emit,
            patch.object(live.local, "model_path", return_value="model"),
            patch.object(live.local, "whisper", side_effect=whisper),
        ):
            live.main("en")
        return [c.args[0] for c in emit.call_args_list], heard[1:]  # 第一次是载入模型

    def test_sentence_is_ready_before_the_pause_ends(self):
        events, heard = self.listen(quiet(1), tone(1.5), quiet(2))
        full = [h for h in heard if not h[1]]
        self.assertEqual(len(full), 1, heard)
        self.assertEqual(heard[-1], full[0])  # 停下来以后不再出草稿
        final = [e for e in events if e["t"] == "final"]
        self.assertEqual([e["text"] for e in final], [events[-2]["text"]])
        self.assertAlmostEqual(final[0]["end"], 2.75, delta=0.1)

    def test_prompt_is_empty_without_vocabulary(self):
        self.assertEqual(live.local.prompt("", ""), "")
        self.assertEqual(live.local.prompt("Demo, Acme.", ""), "Demo, Acme.")
        self.assertEqual(live.local.prompt("Demo", "Hello."), "Demo. Hello.")
        self.assertEqual(live.local.prompt(" ", "x" * 200), "x" * 150)

    def test_speaker_goes_on_after_a_short_break(self):
        # 只歇了 0.4 秒又接着说，提前认的那次不算数，整句重新认
        events, heard = self.listen(quiet(1), tone(1), quiet(0.4), tone(1), quiet(1))
        full = [h for h in heard if not h[1]]
        self.assertEqual(len(full), 2, heard)
        self.assertGreater(full[1][0], full[0][0] + 1)
        self.assertEqual([e["t"] for e in events].count("final"), 1)


if __name__ == "__main__":
    unittest.main()
