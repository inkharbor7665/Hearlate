"""独立配置、密钥边界、录音保留和安装安全回归测试。"""

import datetime as dt
import json
import os
import re
import subprocess
import sys
import tempfile
import unittest
import urllib.error
from pathlib import Path
from unittest.mock import Mock, patch

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from meeting_translate import archive, cloud, config, live, pipeline, translation  # noqa: E402


class TestScripts(unittest.TestCase):
    def test_variables_next_to_chinese_are_braced(self):
        """系统自带的 bash 在非中文环境里，会把紧跟着的中文字节当成变量名的一部分。"""
        files = [*ROOT.glob("*.sh"), *ROOT.glob("*/*.sh"), *ROOT.glob(".github/workflows/*.yml")]
        self.assertGreater(len(files), 4)
        for path in files:
            text = path.read_text(encoding="utf-8")
            self.assertEqual(re.findall(r"\$[A-Za-z_][A-Za-z0-9_]*[^\x00-\x7f]", text), [], path)


class TestRuntime(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.home = self.base / "profile with spaces"
        self.home.mkdir()
        self.file = self.home / "config.json"
        env = patch.dict(
            os.environ, MEETING_HOME=str(self.home), MEETING_OUTPUT_DIR="", MEETING_LOG_DIR=""
        )
        env.start()
        self.addCleanup(env.stop)

    def test_empty_profile(self):
        cfg = config.load_config()
        self.assertFalse(self.file.exists())
        self.assertEqual(cfg["language"], "auto")
        self.assertEqual(cfg["customer_glossaries"], {})
        self.assertEqual(cfg["vocabulary"], "")
        self.assertEqual(cfg["meeting_context"], "")
        self.assertEqual(config.output_dir(cfg), self.home / "Archives")
        self.assertEqual(cfg["python"], "")  # 留空就用应用自带的
        self.assertEqual(pipeline.status_path(self.base / "test"), self.home / "status/test.json")
        self.assertNotIn("api_key", json.dumps(cfg).lower())

    def test_custom_paths_and_overrides(self):
        config.atomic_json(
            self.file,
            {"output_dir": "shared", "python": "runtime/bin/python", "ffmpeg": "/旧版本留下的配置"},
        )
        cfg = config.load_config()
        self.assertEqual(config.output_dir(cfg), self.home / "shared")
        self.assertEqual(config.data_path(cfg["python"]), self.home / "runtime/bin/python")
        self.assertEqual(config.data_path("~/test"), Path.home() / "test")
        with patch.dict(
            os.environ, MEETING_OUTPUT_DIR=str(self.base / "results"), MEETING_LOG_DIR="log"
        ):
            self.assertEqual(config.output_dir(cfg), self.base / "results")
            config.log("worker", "hello")
            self.assertTrue((self.home / "log/worker.log").exists())

    def test_bad_config_never_falls_back_to_cloud(self):
        for text in (
            "{",
            "[]",
            '{"live_asr":"unknown"}',
            '{"final_asr":false}',
            '{"keep_raw":1}',
            '{"output_dir":""}',
            '{"customer_glossaries":{"test":5}}',
            '{"chat_base_url":"http://example.invalid"}',
            '{"chat_base_url":"https://a:b@example.invalid"}',
        ):
            self.file.write_text(text)
            with self.assertRaises(ValueError):
                config.load_config()
            self.assertEqual(text, self.file.read_text())

    def test_meeting_cannot_override_services_or_tools(self):
        meta = {
            "started": "2024-02-01T12:00:00Z",
            "language": "zh",
            "vocabulary": "Demo",
            "chat_base_url": "https://example.invalid",
            "python": "other",
            "output_dir": "other",
        }
        config.atomic_json(self.base / "meta.json", meta)
        cfg, _, _ = pipeline.read_meeting(self.base)
        self.assertEqual(cfg["language"], "zh")
        self.assertEqual(cfg["vocabulary"], "Demo")
        for key in ("chat_base_url", "python", "output_dir"):
            self.assertEqual(cfg[key], config.DEFAULT_CONFIG[key])

    def test_key_from_env_never_persisted(self):
        with (
            patch.dict(os.environ, DEEPSEEK_API_KEY="simulated"),
            patch.object(cloud.subprocess, "run") as shell,
        ):
            self.assertEqual(cloud.keychain_key("demo", "DEEPSEEK_API_KEY"), "simulated")
            shell.assert_not_called()
            self.assertNotIn("simulated", json.dumps(config.load_config()))
            self.assertFalse(self.file.exists())

    def test_error_codes_without_details(self):
        self.assertEqual(config.describe(OSError(61, "/secret/path")), "ConnectionRefusedError errno 61")
        self.assertEqual(config.describe(urllib.error.URLError(TimeoutError())), "URLError TimeoutError")
        self.assertEqual(
            config.describe(subprocess.CalledProcessError(8, ["tool", "private"])),
            "CalledProcessError returncode 8",
        )
        self.assertEqual(config.describe(ValueError("private words")), "ValueError")

    def test_cloud_failures_leave_code_in_log(self):
        cfg = config.load_config()
        body = Mock(read=Mock(return_value=b"private words"))
        for code, kind in ((401, "PermanentError"), (402, "PermanentError"), (503, "ServiceError")):
            error = urllib.error.HTTPError("https://example.invalid", code, "x", {}, body)
            with (
                patch.dict(os.environ, DEEPSEEK_API_KEY="simulated"),
                patch.object(cloud._opener, "open", side_effect=error),
                self.assertRaises(RuntimeError),
            ):
                translation.translate_all(cfg, [{"speaker": "我", "text": "private words"}], Mock())
            text = (self.home / "Logs/finalize.log").read_text(encoding="utf-8")
            self.assertIn(f"{kind} HTTP {code}", text)
        with (
            patch.dict(os.environ, DEEPSEEK_API_KEY=""),
            patch.object(cloud.subprocess, "run", return_value=Mock(returncode=44)),
            self.assertRaises(RuntimeError),
        ):
            translation.translate_all(cfg, [{"speaker": "我", "text": "private words"}], Mock())
        text = (self.home / "Logs/finalize.log").read_text(encoding="utf-8")
        self.assertIn("MissingKeyError", text)
        for secret in ("private words", "simulated"):
            self.assertNotIn(secret, text)

    def test_archive_does_not_follow_symlink(self):
        base = self.home / "archives"
        base.mkdir()
        other = self.home / "other"
        other.mkdir()
        link = base / "link"
        link.symlink_to(other, target_is_directory=True)
        started = dt.datetime(2024, 2, 1)
        folders = [
            archive.reserve_folder(base, {"name": "test"}, started, prev) for prev in (link, other, None)
        ]
        self.assertTrue(all(f.parent == base and f.is_dir() and not f.is_symlink() for f in folders))
        self.assertEqual(len(set(folders)), 3)
        self.assertEqual(archive.reserve_folder(base, {}, started, folders[0]), folders[0])

    def test_only_managed_recordings_go_to_trash(self):
        cfg = dict(config.DEFAULT_CONFIG, trash_dir="trash")
        external = self.base / "external"
        managed = self.home / "录制中" / "demo"
        external.mkdir()
        managed.mkdir(parents=True)
        archive.retire_recording(cfg, external)
        self.assertTrue(external.is_dir())
        archive.retire_recording(cfg, managed)
        self.assertFalse(managed.exists())
        self.assertEqual(len(list((self.home / "trash").glob("*/demo"))), 1)

    def test_offline_live_worker_protocol(self):
        feed = Mock()
        feed.take.side_effect = [([np.ones(16000, dtype="f") * 0.1], False)] + [([], True)] * 9
        result = [dict(text="Hello", start=0, end=1)]
        with (
            patch.object(live, "Feed", return_value=feed),
            patch.object(live, "emit") as emit,
            patch.object(live.local, "model_path", return_value="model"),
            patch.object(live.local, "whisper", return_value=result),
        ):
            live.main("en")
        events = [c.args[0] for c in emit.call_args_list]
        self.assertEqual([e["t"] for e in events], ["ready", "partial", "final"])
        self.assertEqual(events[1]["uid"], events[2]["uid"])
        self.assertEqual(events[2]["end"], 1)

    def test_install_refuses_existing_app(self):
        target = self.base / "Hearlate.app"
        target.mkdir()
        marker = target / "marker"
        marker.write_text("unchanged")
        result = subprocess.run(
            ["bash", str(ROOT / "install.sh")],
            env={**os.environ, "MEETING_INSTALL_DIR": str(self.base)},
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("未覆盖", result.stderr)
        self.assertEqual(marker.read_text(), "unchanged")
        self.assertFalse(self.file.exists())
