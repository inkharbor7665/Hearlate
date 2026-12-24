"""实时识别进程：按句上传、拒绝和断线时的表现。语音用合成的声调代替，云端是本机假服务器。"""

import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / "tests"))

from fake_server import FakeServer  # noqa: E402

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


if __name__ == "__main__":
    unittest.main()
