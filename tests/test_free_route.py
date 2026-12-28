"""免费路线：配置、不联系云端、会后整理、可疑译文提醒和「复制给 AI 写纪要」。句子全是编的。

翻译小程序用一个假的代替，不需要语言包。
"""

import contextlib
import io
import json
import os
import sys
import tempfile
import unittest
import wave
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import numpy as np

import hearlate
from meeting_translate import (
    apple,
    cloud,
    config,
    library,
    local,
    providers,
    quality,
    system,
    translation,
)
from meeting_translate import pipeline as f
from meeting_translate import transcription as stt

# 假的翻译小程序：按原文里的记号决定结果，不联网
FAKE_TOOL = """
import json, sys
for line in sys.stdin:
    r = json.loads(line)
    reply = {"id": r["id"], "source": "en"}
    if "NOPACK" in r["text"]:
        reply["error"] = "not_installed"
    elif "KLINGON" in r["text"]:
        reply["error"] = "unsupported"
    elif "discount" in r["text"]:
        reply["text"] = "现金支付可以打五折。"
    else:
        reply["text"] = "你好。"
    print(json.dumps(reply, ensure_ascii=False), flush=True)
"""

FREE = dict(service_route="free", live_asr="system", final_asr="system", language="en")


def silence_and_tone(path, seconds, loud):
    data = np.random.default_rng(3).integers(-1600, 1600, 16000 * seconds, dtype="<i2")
    with wave.open(str(path), "wb") as h:
        h.setparams((1, 2, 16000, 0, "NONE", "NONE"))
        h.writeframes((data if loud else data * 0).tobytes())


class Case(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.tool = self.root / "translate-tool"
        # 子进程不会继承父进程的 -B。禁止往已签名的应用包里写入字节码。
        self.tool.write_text(f"#!{sys.executable} -IB\n{FAKE_TOOL}", encoding="utf-8")
        self.tool.chmod(0o755)
        # 任何联网都算失败
        self.net = Mock(side_effect=AssertionError("免费路线联了网"))
        for patcher in [
            patch.dict(
                os.environ,
                MEETING_HOME=str(self.root),
                MEETING_UI_LANG="zh-Hans",
                MEETING_KEEP_RAW="1",
                MEETING_OUTPUT_DIR=str(self.root / "out"),
            ),
            patch.object(apple, "tool", lambda: str(self.tool)),
            patch.object(cloud.urllib.request, "urlopen", self.net),
            patch.object(cloud.urllib.request.OpenerDirector, "open", self.net),
        ]:
            patcher.start()
            self.addCleanup(patcher.stop)

    def write_config(self, **values):
        (self.root / "config.json").write_text(json.dumps(values), encoding="utf-8")


class TestRoute(Case):
    def test_free_route_reads_on_device_settings_without_rewriting_the_file(self):
        saved = dict(
            service_route="free", live_asr="xai", final_asr="openai", fallback_provider="openai"
        )
        self.write_config(**saved)
        cfg = config.load_config()
        self.assertEqual(
            (cfg["live_asr"], cfg["final_asr"], cfg["fallback_provider"]), ("system", "system", "")
        )
        self.assertEqual(json.loads((self.root / "config.json").read_text()), saved)

    def test_other_values_keep_the_current_behavior(self):
        for route in ("", "own_keys", None):
            with self.subTest(route=route):
                values = dict(live_asr="xai", final_asr="xai", fallback_provider="openai")
                if route is not None:
                    values["service_route"] = route
                self.write_config(**values)
                cfg = config.load_config()
                self.assertFalse(providers.free_route(cfg))
                self.assertEqual((cfg["live_asr"], cfg["fallback_provider"]), ("xai", "openai"))

    def test_translation_services_are_blocked(self):
        cfg = dict(config.DEFAULT_CONFIG, **FREE)
        with self.assertRaises(cloud.PermanentError) as caught:
            cloud.chat(cfg, "final", [{"role": "user", "content": "hi"}])
        self.assertIn("免费路线", str(caught.exception))
        self.net.assert_not_called()


class TestWarnings(unittest.TestCase):
    def flags(self, source, translated, mt="apple"):
        paragraph = {"text": source, "zh": translated}
        if mt:
            paragraph["mt"] = mt
        return set(quality.warnings(paragraph).split("、")) - {""}

    def test_known_mistranslations_are_flagged(self):
        for source, translated, label in [
            ("Damos um desconto de cinco por cento à vista.", "现金支付可以打五折。", "数字待核实"),
            ("O preço unitário é de cinquenta centavos.", "单价是50美分。", "金额待核实"),
            (
                "Precisamos de trinta por cento de entrada.",
                "我们需要百分之三十的入场。",
                "付款条件待核实",
            ),
            ("Pode pagar em três parcelas sem juros.", "可以分三个配额支付，有利息。", "付款条件待核实"),
            ("Te damos un descuento del cinco por ciento.", "我们给你百分之五。", "折扣待核实"),
            ("We need a thirty percent down payment.", "我们需要百分之三十的首映。", "付款条件待核实"),
        ]:
            with self.subTest(source=source, translated=translated):
                self.assertIn(label, self.flags(source, translated))

    def test_correct_translations_are_not_flagged(self):
        for source, translated in [
            ("Precisamos de trinta por cento de entrada.", "我们需要百分之三十的首付。"),
            ("Pode pagar em três parcelas sem juros.", "可以分三期支付，免息。"),
            ("A entrada do prédio fica à direita.", "大楼的入口在右边。"),
            ("We can give you a five percent discount.", "我们可以给您百分之五的折扣。"),
            ("You can pay in three monthly installments.", "您可以按月分三期付款。"),
        ]:
            with self.subTest(source=source):
                self.assertEqual(self.flags(source, translated), set())

    def test_term_checks_only_apply_to_on_device_translation(self):
        source, translated = "Te damos un descuento del cinco por ciento.", "我们给你百分之五。"
        self.assertNotIn("折扣待核实", self.flags(source, translated, mt=None))

    def test_live_checker_answers_line_by_line(self):
        asked = io.StringIO(
            "not json\n"
            + json.dumps({"id": 7, "text": "Te damos un descuento.", "zh": "我们给你。"})
            + "\n"
        )
        out = io.StringIO()
        with patch.dict(os.environ, MEETING_UI_LANG="zh-Hans"):
            apple.serve_checks(asked, out)
        self.assertEqual(json.loads(out.getvalue()), {"id": 7, "warnings": ["折扣待核实"]})


class TestTool(Case):
    def test_results_keep_order_and_reasons(self):
        texts = ["Hello.", "NOPACK", "KLINGON"]
        got = apple.translate(texts, "auto", "zh-Hans")
        self.assertEqual(got[0]["text"], "你好。")
        self.assertEqual([item.get("error") for item in got[1:]], ["not_installed", "unsupported"])

    def test_missing_tool_is_not_retryable(self):
        with patch.object(apple, "tool", lambda: None), self.assertRaises(apple.NotReady):
            apple.translate(["Hello."], "en", "zh-Hans")


class TestProcessing(Case):
    def setUp(self):
        super().setUp()
        self.rec = self.root / "record"
        self.rec.mkdir()
        meta = dict(started="2026-01-05T09:00:00Z", name="Pricing call", language="en", vocabulary="")
        note = {"at": 0.5, "text": "Ask about the deposit"}
        (self.rec / "notes.jsonl").write_text(json.dumps(note) + "\n", encoding="utf-8")
        (self.rec / "meta.json").write_text(json.dumps(meta), encoding="utf-8")
        silence_and_tone(self.rec / "system.wav", 4, loud=True)
        silence_and_tone(self.rec / "mic.wav", 4, loud=False)
        self.write_config(**FREE)
        self.said = "We can give you a five percent discount."
        for patcher in [
            patch.object(system, "transcribe", lambda *a, **kw: self.words()),
            patch.object(system, "ready", lambda language: True),
            patch.object(local, "installed", lambda: False),
            patch.object(f, "log", Mock()),
            patch.object(stt, "log", Mock()),
            patch.object(translation, "log", Mock()),
        ]:
            patcher.start()
            self.addCleanup(patcher.stop)

    def words(self):
        pieces = self.said.split()
        step = 2.0 / len(pieces)
        return [
            {"text": " " + w, "start": i * step, "end": (i + 1) * step} for i, w in enumerate(pieces)
        ]

    def state(self):
        return json.loads(Path(f.status_path(str(self.rec))).read_text())

    def test_completes_without_any_key_and_without_minutes(self):
        self.assertEqual(f.main(str(self.rec)), 0, self.state())
        state = self.state()
        self.assertEqual(state["state"], "done")
        folder = Path(state["folder"])
        text = (folder / "全文.txt").read_text()
        self.assertIn("打五折", text)
        self.assertIn("数字待核实", text)
        self.assertNotIn("待补", text)
        data = json.loads((folder / "会议数据.json").read_text())
        self.assertIn("Apple 系统翻译", data["engine_note"])
        self.assertNotIn("识别 识别", data["engine_note"])
        self.assertEqual(data["summary"], "")
        self.net.assert_not_called()

        with patch.dict(os.environ, MEETING_UI_LANG="en"):
            copied = library.clipboard_text(str(folder))
        for part in (
            "Pricing call",
            "Ask about the deposit",
            "five percent discount",
            "[00:00]",
            "Simplified Chinese",
        ):
            self.assertIn(part, copied)
        self.assertIn("打五折", copied)
        self.assertIn("[00:00] 对方", copied)  # 每句带时间和发言人
        self.assertIn("译文是机器自动翻译的", copied)
        self.net.assert_not_called()

        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = hearlate.main(["minutes-text", str(folder), "--template", "sales"])
        self.assertFalse(code)
        self.assertIn("five percent discount", json.loads(out.getvalue())["text"])

    def test_reorganizing_keeps_minutes_written_on_another_route(self):
        self.assertEqual(f.main(str(self.rec)), 0, self.state())
        data = Path(self.state()["folder"]) / "会议数据.json"
        saved = json.loads(data.read_text())
        saved["summary"] = "## 讨论\n- 以前写好的纪要"
        data.write_text(json.dumps(saved, ensure_ascii=False), encoding="utf-8")
        self.assertEqual(f.main(str(self.rec)), 0, self.state())
        self.assertIn("以前写好的纪要", json.loads(data.read_text())["summary"])
        with self.assertRaisesRegex(config.UserError, "会丢掉已有的纪要"):
            library.redo(self.state()["folder"])

    def test_term_warnings_survive_saving(self):
        self.said = "Te damos un descuento del cinco por ciento."
        with patch.object(apple, "translate", self.without_discount):
            self.assertEqual(f.main(str(self.rec)), 0, self.state())
        shown = library.show(self.state()["folder"])
        self.assertIn("折扣待核实", shown["paragraphs"][0]["warnings"])

    def without_discount(self, texts, source, target):
        return [{"text": "我们给你百分之五。", "source": "es"} for _ in texts]

    def test_missing_language_pack_keeps_the_originals_and_says_what_to_do(self):
        self.said = "NOPACK words here."
        self.assertEqual(f.main(str(self.rec)), 1)
        state = self.state()
        self.assertEqual(state["state"], "failed")
        self.assertIn("翻译语言包", state["message"])
        folder = Path(state["folder"])
        self.assertIn("NOPACK words here.", (folder / "全文.txt").read_text())
        self.net.assert_not_called()

    def test_unsupported_language_is_not_left_pending(self):
        self.said = "KLINGON words here."
        self.assertEqual(f.main(str(self.rec)), 0, self.state())
        text = (Path(self.state()["folder"]) / "全文.txt").read_text()
        self.assertIn("Apple 翻译不支持", text)


if __name__ == "__main__":
    unittest.main()
