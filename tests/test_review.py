"""使用虚构交易和隔离目录检验核对、导出与会后识别。"""

import json
import os
import re
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
from meeting_translate import exports, mcp, pipeline, quality  # noqa: E402


def row(start, end, text, zh="", speaker="甲"):
    return dict(start=start, end=end, speaker=speaker, text=text, zh=zh)


def meeting(*rows):
    return dict(
        name="询价",
        date_text="06/18",
        duration=21,
        paragraphs=rows,
        summary="隐藏纪要",
        notes=[{"text": "私人笔记"}],
    )


class ReviewTests(unittest.TestCase):
    def test_quote_pairs(self):
        for case in json.loads((ROOT / "tests/quote_pairs.json").read_text(encoding="utf8")):
            with self.subTest(case=case["id"]):
                src_lang = case.get("source_lang", "")
                dst_lang = case.get("target_lang", "")
                self.assertFalse(
                    quality.warnings(row(0, 1, case["source"], case["correct"]), src_lang, dst_lang)
                )
                if "incorrect" in case:
                    self.assertTrue(
                        quality.warnings(
                            row(0, 1, case["source"], case["incorrect"]), src_lang, dst_lang
                        )
                    )

    @patch.dict(os.environ, MEETING_UI_LANG="zh-Hans")
    def test_single_language_exports(self):
        data = meeting(
            row(0, 2, "private", "译文"),
            row(2, 3, "missing"),
            dict(row(4, 5, "failed", "failed"), translation_failed=True),
        )
        for kind in exports.FORMATS:
            with self.subTest(kind=kind):
                target = exports.render(data, kind, "target")
                self.assertNotRegex(target, "private|missing|failed|私人笔记|隐藏纪要")
                self.assertIn("译文", target)
                self.assertIn("翻译待补", target)
                source = exports.render(data, kind, "source")
                self.assertIn("private", source)
                self.assertNotRegex(source, "译文|私人笔记|隐藏纪要")
        fields = json.loads(exports.render(data, "json", "target"))["paragraphs"][0]
        self.assertEqual(set(fields), {"start", "end", "speaker", "zh"})
        self.assertEqual(json.loads(exports.render(data, "json"))["summary"], "隐藏纪要")

    def test_interruption_and_simultaneous_speakers(self):
        rows = [
            row(0, 21, "one two three four five six"),
            row(4, 6, "yes", speaker="乙"),
            row(4.0001, 5, "hello", speaker="丙"),
        ]
        cues = exports.cues(rows, "source")
        self.assertEqual([a for a, *_ in cues], [0, 4, 7, 14])
        last = 0
        for a, b, _, _ in cues:
            self.assertLess(a, b)
            self.assertGreaterEqual(a, last)
            last = b
        for kind in ("srt", "vtt"):
            output = exports.render(meeting(*rows), kind, "source")
            for word in "one two three four five six yes hello 乙 丙".split():
                self.assertEqual(output.count(word), 1)

    def test_pagination_by_paragraph(self):
        for starts in ([0, 1, 1, 2, 3, 4, 4, 4, 5], [2] * 20):
            data = meeting(*(row(s, s + 1, f"word-{i}!") for i, s in enumerate(starts)))
            seen = []
            cursor = 1
            with patch.object(mcp, "_find", return_value=(ROOT, data)), patch.object(mcp, "PAGE", 33):
                for _ in starts:
                    text = mcp.read_meeting("a", "transcript", "00:50", paragraph=cursor)
                    seen.extend(int(x) for x in re.findall(r"word-(\d+)!", text))
                    match = re.search("next_paragraph=([0-9]+)", text)
                    if not match:
                        break
                    self.assertGreater(int(match[1]), cursor)
                    cursor = int(match[1])
            self.assertEqual(seen, list(range(len(starts))))

    def test_audio_routing_consent_precedes_transcription(self):
        with tempfile.TemporaryDirectory() as temp, patch.dict(os.environ, MEETING_HOME=temp):
            directory = Path(temp)
            meta = {"local_audio": True}
            for provider, approved, allowed in [
                ("xai", "", False),
                ("openai", "xai", False),
                ("xai", "xai", True),
                ("system", "", True),
                ("whisper", "", True),
            ]:
                with (
                    self.subTest(provider=provider, approved=approved),
                    patch.dict(os.environ, MEETING_AUDIO_APPROVED=approved),
                    patch.object(
                        pipeline, "read_meeting", return_value=({"final_asr": provider}, meta, None)
                    ),
                    patch.object(pipeline, "transcribe", return_value=([], 0)) as transcribe,
                ):
                    self.assertEqual(pipeline.organize(directory), 1)
                    self.assertEqual(transcribe.called, allowed)
