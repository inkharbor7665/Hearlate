"""第一阶段功能单元测试：实时滚动会议纪要、实时议题/结论/待办、AI 专有名词纠错、字幕校准覆盖、默认配置。"""

import io
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))

import hearlate  # noqa: E402
from meeting_translate import assistant, cloud, config, fixes  # noqa: E402


class TestPhase1Backend(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.rec = self.home / "录制中" / "20261228-100000-abc123"
        self.rec.mkdir(parents=True)
        (self.rec / "meta.json").write_text(
            json.dumps({"name": "季度评审", "vocabulary": "Hearlate, Kubernetes"}, ensure_ascii=False),
            encoding="utf-8",
        )
        env = patch.dict(
            os.environ,
            MEETING_HOME=str(self.home),
            MEETING_UI_LANG="zh-Hans",
            XAI_API_KEY="test-key",
            DEEPSEEK_API_KEY="test-key",
        )
        env.start()
        self.addCleanup(env.stop)

    def _write_live(self, rows):
        body = "".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows)
        (self.rec / "live.jsonl").write_text(body, encoding="utf-8")

    def test_defaults_include_phase1_flags(self):
        cfg = config.load_config()
        self.assertIs(cfg["hide_from_share"], False)
        self.assertIs(cfg["live_minutes"], True)
        self.assertIs(cfg["caption_calibration"], True)
        self.assertIs(cfg["ai_term_correction"], True)

    def test_live_jsonl_calibration_override_preserves_order(self):
        self._write_live(
            [
                {"uid": 1, "start": 2.0, "end": 5.0, "text": "hear late draft", "zh": "草稿译文"},
                {"uid": 2, "start": 6.0, "end": 9.0, "text": "Second line", "zh": "第二句"},
                {"uid": 1, "start": 2.0, "end": 5.0, "text": "Hearlate calibrated", "zh": "Hearlate 校准译文", "calibrated": True},
            ]
        )
        lines = assistant._read_live_lines(self.rec)
        self.assertEqual(len(lines), 2)
        self.assertEqual(lines[0]["text"], "Hearlate calibrated")
        self.assertEqual(lines[0]["zh"], "Hearlate 校准译文")
        self.assertEqual(lines[1]["text"], "Second line")

    def test_live_minutes_rolling_incremental_and_cache(self):
        self._write_live(
            [
                {"uid": 1, "start": 5.0, "end": 10.0, "text": "Quote is USD 48,500", "zh": "报价 48,500 美元"},
                {"uid": 2, "start": 18.0, "end": 24.0, "text": "We agree on the draft", "zh": "我们同意先出草稿"},
                {"uid": 3, "start": 32.0, "end": 38.0, "text": "Elena will send contract Friday", "zh": "Elena 周五前发合同"},
            ]
        )
        (self.rec / "notes.jsonl").write_text(
            json.dumps({"at": 20.0, "text": "重点核对运费"}) + "\n", encoding="utf-8"
        )
        reply1 = json.dumps(
            {
                "summary": "双方对齐 48,500 美元报价并确认先出草稿。",
                "topics": [
                    {"title": "报价与合同", "time": "00:05", "status": "ongoing", "points": ["48,500 美元"]}
                ],
                "decisions": [
                    {"text": "先出合同草稿", "time": "00:18"},
                    {"text": "先出合同草稿", "time": "00:18"},
                ],
                "todos": [
                    {"text": "发送合同", "owner": "Elena", "due": "周五", "time": "00:32"}
                ],
            },
            ensure_ascii=False,
        )
        with patch.object(cloud, "chat", return_value=reply1) as mock_chat:
            first = assistant.live_minutes(str(self.rec))
            self.assertTrue(first["changed"])
            self.assertEqual(first["processed_count"], 3)
            self.assertEqual(len(first["topics"]), 1)
            self.assertEqual(first["topics"][0]["start"], 5.0)
            self.assertEqual(len(first["decisions"]), 1)  # 已去重
            self.assertEqual(first["decisions"][0]["start"], 18.0)
            self.assertEqual(first["todos"][0]["owner"], "Elena")
            self.assertEqual(first["todos"][0]["start"], 32.0)

            # 没有新发言时不重复调用模型
            cached = assistant.live_minutes(str(self.rec))
            self.assertFalse(cached["changed"])
            self.assertEqual(mock_chat.call_count, 1)

        # 新增发言后增量更新，会带上已有纪要
        with (self.rec / "live.jsonl").open("a", encoding="utf-8") as f:
            f.write(json.dumps({"uid": 4, "start": 65.0, "end": 72.0, "text": "Next topic: rollout", "zh": "下个议题：上线排期"}, ensure_ascii=False) + "\n")
        reply2 = json.dumps(
            {
                "summary": "报价已定，正在讨论上线排期。",
                "topics": [
                    {"title": "报价与合同", "time": "00:05", "status": "done", "points": ["48,500 美元"]},
                    {"title": "上线排期", "time": "01:05", "status": "ongoing", "points": ["确认发布窗口"]},
                ],
                "decisions": [{"text": "先出合同草稿", "time": "00:18"}],
                "todos": [{"text": "发送合同", "owner": "Elena", "due": "周五", "time": "00:32"}],
            },
            ensure_ascii=False,
        )
        with patch.object(cloud, "chat", return_value=reply2) as mock_chat:
            second = assistant.live_minutes(str(self.rec))
            self.assertTrue(second["changed"])
            self.assertEqual(second["processed_count"], 4)
            self.assertEqual([t["status"] for t in second["topics"]], ["done", "ongoing"])
            self.assertEqual(second["topics"][1]["start"], 65.0)
            user_prompt = mock_chat.call_args.args[2][1]["content"]
            self.assertIn("已有纪要", user_prompt)
            self.assertIn("重点核对运费", user_prompt)

    def test_live_minutes_cli_and_guards(self):
        self._write_live([{"uid": 1, "start": 0.0, "end": 3.0, "text": "Hello", "zh": "你好"}])
        reply = json.dumps({"summary": "开场问候", "topics": [], "decisions": [], "todos": []}, ensure_ascii=False)
        buf = io.StringIO()
        with patch.object(cloud, "chat", return_value=reply), patch.object(sys, "stdout", buf):
            code = hearlate.main(["live-minutes", "--force", str(self.rec)])
        self.assertEqual(code, 0)
        last = json.loads(buf.getvalue().splitlines()[-1])
        self.assertEqual(last["type"], "result")
        self.assertEqual(last["summary"], "开场问候")

        # 免费模式不能偷偷调付费服务
        (self.home / "config.json").write_text(json.dumps({"service_route": "free"}), encoding="utf-8")
        with self.assertRaises(config.UserError):
            assistant.live_minutes(str(self.rec), force=True)

        # 目录逃逸被拦截
        other = self.home / "outside"
        other.mkdir()
        (other / "live.jsonl").write_text('{"start":0,"end":1,"text":"hi"}\n', encoding="utf-8")
        with self.assertRaises(config.UserError):
            assistant.live_minutes(str(other), force=True)

    def test_ai_term_correction_and_session_fixes(self):
        paras = [
            {"start": 0.0, "end": 4.0, "speaker": "对方", "text": "We deployed cube net ease for 海尔雷特."},
            {"start": 5.0, "end": 8.0, "speaker": "我", "text": "Great, 海尔雷特 works well."},
        ]
        cfg = {**config.DEFAULT_CONFIG, "vocabulary": "Hearlate, Kubernetes"}
        reply = json.dumps(
            {
                "replacements": [
                    {"wrong": "cube net ease", "right": "Kubernetes"},
                    {"wrong": "海尔雷特", "right": "Hearlate"},
                    {"wrong": "absent term", "right": "Ignored"},
                    {"wrong": "We", "right": "TooShort"},
                ]
            },
            ensure_ascii=False,
        )
        with patch.object(cloud, "chat", return_value=reply):
            applied = fixes.ai_correct_terms(cfg, paras)
        self.assertEqual(applied, {"cube net ease": "Kubernetes", "海尔雷特": "Hearlate"})
        self.assertEqual(paras[0]["text"], "We deployed Kubernetes for Hearlate.")
        self.assertEqual(paras[1]["text"], "Great, Hearlate works well.")

        # 读取 live_fixes.json
        (self.rec / "live_fixes.json").write_text(
            json.dumps({"海尔雷特": "Hearlate", "same": "same", "": "x"}, ensure_ascii=False),
            encoding="utf-8",
        )
        self.assertEqual(fixes.read_session_fixes(self.rec), {"海尔雷特": "Hearlate"})


if __name__ == "__main__":
    unittest.main()
