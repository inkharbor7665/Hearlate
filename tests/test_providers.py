import json
import os
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch
from urllib.parse import parse_qs

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path[:0] = [str(ROOT), str(ROOT / "tests")]

from fake_server import FakeServer, chat_reply  # noqa: E402

from meeting_translate import cloud, config, library, privacy, providers, speech, system, text  # noqa: E402
from meeting_translate.audio import SR  # noqa: E402

KEYS = {
    preset["env"]: "test-key"
    for group in (providers.CHAT, providers.SPEECH)
    for preset in group.values()
    if preset["env"]
}


class Case(unittest.TestCase):
    def setUp(self):
        home = tempfile.TemporaryDirectory()
        self.addCleanup(home.cleanup)
        self.server = FakeServer()
        self.addCleanup(self.server.close)
        for patcher in (
            patch.dict(os.environ, {**KEYS, "MEETING_HOME": home.name, "MEETING_UI_LANG": "zh-Hans"}),
            patch.object(cloud.time, "sleep", Mock()),
        ):
            patcher.start()
            self.addCleanup(patcher.stop)

    def cfg(self, **values):
        return {**config.DEFAULT_CONFIG, **values}


class TestStandardConnection(Case):
    def test_standard_providers_list(self):
        self.assertEqual(
            providers.standard_providers(),
            ["openai", "qwen", "gemini", "xai", "groq", "mistral"],
        )

    def test_candidate_only_and_no_fallback(self):
        with (
            patch.object(cloud, "read_key", side_effect=AssertionError("old key")),
            patch.object(
                cloud,
                "fetch",
                side_effect=[{"text": "", "words": []}, chat_reply("Friday"), chat_reply("meeting")],
            ) as send,
        ):
            result = library.check_standard("candidate")
            self.assertTrue(result["ok"])
            self.assertTrue(result["sample"].endswith("→ Friday"))
        self.assertEqual(send.call_count, 3)
        for call in send.call_args_list:
            self.assertTrue(call.args[0].startswith(providers.CHAT["xai"]["base_url"] + "/"))
            self.assertEqual(call.args[1]["Authorization"], "Bearer candidate")

    def test_all_in_one_providers_verified_with_candidate_key(self):
        speech_replies = {
            "openai": {"text": ""},
            "gemini": {"status": "completed", "steps": []},
            "qwen": chat_reply(""),
            "groq": {"text": "", "segments": []},
            "mistral": {"text": "", "segments": []},
        }
        for provider, speech_reply in speech_replies.items():
            with self.subTest(provider):
                with (
                    patch.object(cloud, "read_key", side_effect=AssertionError("old key")),
                    patch.object(
                        cloud,
                        "fetch",
                        side_effect=[speech_reply, chat_reply("Friday"), chat_reply("meeting")],
                    ) as send,
                ):
                    result = library.check_standard("candidate", provider)
                    self.assertTrue(result["ok"])
                    self.assertTrue(result["sample"].endswith("→ Friday"))
                self.assertEqual(send.call_count, 3)
                speech_call, live_call, summary_call = send.call_args_list
                self.assertTrue(
                    speech_call.args[0].startswith(providers.SPEECH[provider]["base_url"] + "/")
                )
                if provider == "gemini":
                    self.assertEqual(speech_call.args[1]["x-goog-api-key"], "candidate")
                else:
                    self.assertEqual(speech_call.args[1]["Authorization"], "Bearer candidate")
                for call in (live_call, summary_call):
                    self.assertTrue(call.args[0].startswith(providers.CHAT[provider]["base_url"] + "/"))
                    self.assertEqual(call.args[1]["Authorization"], "Bearer candidate")

    def test_non_standard_provider_rejected(self):
        for bad in ("deepseek", "siliconflow", "custom", "nope"):
            with self.subTest(bad), self.assertRaises(config.UserError):
                library.check_standard("candidate", bad)

    def test_summary_failure_and_malformed_speech(self):
        for replies in (
            [{}],
            [{"text": ""}, chat_reply("ok"), cloud.ServiceError("failure", 402)],
        ):
            with patch.object(cloud, "fetch", side_effect=replies):
                with self.assertRaises(config.UserError):
                    library.check_standard("candidate")


class TestRegistry(unittest.TestCase):
    def test_every_preset_is_complete(self):
        for name, p in providers.CHAT.items():
            with self.subTest(name):
                self.assertIn(p.get("api", "openai"), ("openai", "anthropic"))
                if p["base_url"]:
                    self.assertEqual(providers.check_url(p["base_url"]), p["base_url"])
                self.assertTrue(p["key_service"].startswith("hearlate-"))
                self.assertTrue(p.get("key_optional") or p["key_url"].startswith("https://"))
                self.assertTrue({"live_model", "final_model", "summary_model"} <= p.keys())
        for name, p in providers.SPEECH.items():
            with self.subTest(name):
                self.assertTrue(p["api"] == "local" or p["api"] in speech.ADAPTERS)
                self.assertIn(p["timing"], ("words", "segments", "none"))

    def test_shared_key_uses_same_environment_name(self):
        seen = {}
        for group in (providers.CHAT, providers.SPEECH):
            for p in group.values():
                if p["key_service"]:
                    self.assertEqual(seen.setdefault(p["key_service"], p["env"]), p["env"])

    def test_old_config_still_works(self):
        old = {
            **config.DEFAULT_CONFIG,
            "chat_base_url": "https://api.deepseek.com",
            "chat_key_service": "my-key",
            "final_model": "deepseek-flash",
            "stt_model": "grok-voice-transcribe-2.0",
            "keychain_service": "my-xai",
        }
        chat, stt = providers.chat(old), providers.speech(old)
        self.assertEqual(
            (chat.id, chat.key_service, chat.model), ("deepseek", "my-key", "deepseek-flash")
        )
        self.assertEqual((stt.id, stt.key_service), ("xai", "my-xai"))
        other = providers.chat({**old, "chat_base_url": "https://llm.example.com/v1"})
        self.assertEqual((other.id, other.base_url), ("custom", "https://llm.example.com/v1"))

    def test_custom_address_is_not_used_for_another_provider(self):
        """自定义地址只给「其他兼容服务」，别家的密钥不能跟着发过去。"""
        cfg = {
            **config.DEFAULT_CONFIG,
            "live_asr": "custom",
            "final_asr": "deepgram",
            "stt_base_url": "https://mine.example.com/v1",
        }
        self.assertEqual(providers.speech(cfg, "live").base_url, "https://mine.example.com/v1")
        self.assertEqual(providers.speech(cfg, "final").base_url, "https://api.deepgram.com/v1")
        backup = providers.chat({**cfg, "chat_base_url": "https://mine.example.com"}, "final", "openai")
        self.assertEqual(backup.base_url, "https://api.openai.com/v1")

    def test_bad_addresses(self):
        for url in (
            "http://example.com",
            "https://a:b@example.com",
            "https://example.com/?key=1",
            "ftp://localhost",
            "http://localhost.example.com",
        ):
            with self.subTest(url), self.assertRaises(ValueError):
                providers.check_url(url)
        self.assertEqual(providers.check_url("http://localhost:11434/v1/"), "http://localhost:11434/v1")

    def test_bad_config(self):
        for key, value in (
            ("chat_provider", "nope"),
            ("live_asr", "nope"),
            ("language", "xx"),
            ("target_language", "zh"),
            ("fallback_provider", "nope"),
            ("stt_base_url", "http://example.com"),
        ):
            with self.subTest(key), self.assertRaises(ValueError):
                providers.validate({**config.DEFAULT_CONFIG, key: value})
        providers.validate(config.DEFAULT_CONFIG)


class TestRoute(Case):
    """服务路线 service_route。没写或留空按自带 API，老配置不用改。"""

    def load(self, **values):
        Path(os.environ["MEETING_HOME"], "config.json").write_text(json.dumps(values), encoding="utf-8")
        return config.load_config()

    def test_upgraded_config_behaves_as_before(self):
        old = {
            "chat_provider": "openai",
            "chat_base_url": "https://proxy.example/v1",
            "chat_key_service": "my-own-key",
            "summary_model": "c",
            "fallback_provider": "groq",
            "fallback_model": "spare",
        }
        cfg = self.load(**old)
        self.assertEqual((cfg["service_route"], providers.route(cfg)), ("", "own_keys"))
        main = providers.chat(cfg, "summary")
        self.assertEqual(
            (main.base_url, main.key_service, main.model),
            ("https://proxy.example/v1", "my-own-key", "c"),
        )
        self.assertEqual(providers.chat(cfg, "summary", provider="groq").model, "spare")

    def test_values(self):
        for value in providers.ROUTES:
            self.assertEqual(providers.route(self.load(service_route=value)), value)
        for value in ("vip", "Own_Keys"):
            with self.subTest(value), self.assertRaises(config.UserValueError):
                self.load(service_route=value)
        with self.assertRaises(config.UserValueError):
            self.load(service_route=1)


class TestChat(Case):
    MESSAGES = [{"role": "system", "content": "rules"}, {"role": "user", "content": "hi"}]

    def test_openai_compatible_requests(self):
        self.server.replies["/chat/completions"] = chat_reply("你好")
        for name, preset in providers.CHAT.items():
            if preset.get("api") == "anthropic":
                continue
            with self.subTest(name):
                cfg = self.cfg(chat_provider=name, chat_base_url=self.server.url, final_model="m")
                self.assertEqual(cloud.chat(cfg, "final", self.MESSAGES, json_mode=True), "你好")
                body = self.server.json()
                self.assertEqual((body["model"], body["messages"]), ("m", self.MESSAGES))
                self.assertEqual(body[preset.get("limit_field", "max_tokens")], 8192)
                self.assertEqual(body["response_format"], {"type": "json_object"})
                for key, value in preset["fast"].items():
                    self.assertEqual(body[key], value)
                self.assertEqual(self.server.requests[-1]["headers"]["Authorization"], "Bearer test-key")

    def test_anthropic_request(self):
        self.server.replies["/messages"] = {
            "content": [{"type": "thinking", "thinking": "…"}, {"type": "text", "text": "你好"}],
            "stop_reason": "end_turn",
        }
        cfg = self.cfg(chat_provider="anthropic", chat_base_url=self.server.url)
        self.assertEqual(cloud.chat(cfg, "final", self.MESSAGES), "你好")
        body, headers = self.server.json(), self.server.requests[-1]["headers"]
        self.assertEqual(body["system"], "rules")
        self.assertEqual(body["messages"], [{"role": "user", "content": "hi"}])
        self.assertEqual(body["thinking"], {"type": "disabled"})
        self.assertNotIn("temperature", body)
        self.assertEqual(headers["X-Api-Key"], "test-key")
        self.assertEqual(headers["Anthropic-Version"], "2023-06-01")

    def test_optional_parameters_are_dropped_when_rejected(self):
        """有的型号不许关思考、不认 JSON 模式。去掉可选参数后应能用。"""

        def strict(sent):
            import json

            # 新型号只认 max_completion_tokens，所以这个名字不能跟着去掉
            extra = json.loads(sent["body"]).keys() - {"model", "messages", "max_completion_tokens"}
            return (400, {}) if extra else chat_reply("ok")

        self.server.replies["/chat/completions"] = strict
        cfg = self.cfg(chat_provider="openai", chat_base_url=self.server.url)
        self.assertEqual(cloud.chat(cfg, "final", self.MESSAGES, json_mode=True), "ok")
        self.assertEqual(len(self.server.requests), 2)

    def test_truncated_or_empty_answer_is_an_error(self):
        cfg = self.cfg(chat_provider="custom", chat_base_url=self.server.url, final_model="m")
        for reply in (chat_reply("半截", finish_reason="length"), chat_reply(" "), chat_reply(None)):
            self.server.replies["/chat/completions"] = reply
            with self.assertRaises(ValueError):
                cloud.chat(cfg, "final", self.MESSAGES, retries=1)

    def test_numbers_are_hidden_from_the_cloud(self):
        cases = json.loads((Path(__file__).parent / "privacy_cases.json").read_text())["cases"]
        for line, wanted in cases:
            with self.subTest(line):
                mask = privacy.Mask()
                hidden = mask.hide(line)
                self.assertEqual(hidden, wanted or line)
                self.assertEqual(mask.show(hidden), line)
        sent = []

        def ask(endpoint, messages, **_):
            sent.append(messages[0]["content"])
            return "请打 PHONE_1，不是 PHONE_9"

        message = [{"role": "user", "content": "打 13800138000"}]
        cfg = dict(config.DEFAULT_CONFIG, chat_provider="deepseek", hide_numbers=True)
        with patch.object(cloud, "ask", ask):
            reply = cloud.chat(cfg, "final", message)
            self.assertEqual((sent[-1], reply), ("打 PHONE_1", "请打 13800138000，不是 PHONE_9"))
            self.assertEqual(message[0]["content"], "打 13800138000")  # 不改调用者手里的
            cloud.chat({**cfg, "chat_base_url": "http://localhost:1234/v1"}, "final", message)
            self.assertIn("13800138000", sent[-1])  # 本机模型不用遮
            cloud.chat({**cfg, "hide_numbers": False}, "final", message)
            self.assertIn("13800138000", sent[-1])

    def test_backup_provider(self):
        backup = FakeServer()
        self.addCleanup(backup.close)
        backup.replies["/chat/completions"] = chat_reply("备用")
        self.server.replies["/chat/completions"] = (401, {})
        presets = {**providers.CHAT, "groq": {**providers.CHAT["groq"], "base_url": backup.url}}
        cfg = self.cfg(chat_provider="deepseek", chat_base_url=self.server.url)
        with patch.object(providers, "CHAT", presets):
            with self.assertRaises(cloud.PermanentError):
                cloud.chat(cfg, "final", self.MESSAGES)
            cfg.update(fallback_provider="groq", fallback_model="backup-model")
            self.assertEqual(cloud.chat(cfg, "final", self.MESSAGES), "备用")
        self.assertEqual(backup.json()["model"], "backup-model")

    def test_redirect_does_not_carry_the_key_away(self):
        other = FakeServer()
        self.addCleanup(other.close)
        self.server.replies["/chat/completions"] = (307, {"to": other.url + "/chat/completions"})
        cfg = self.cfg(chat_provider="deepseek", chat_base_url=self.server.url)
        with self.assertRaises(cloud.ServiceError):
            cloud.chat(cfg, "final", self.MESSAGES, retries=1)
        self.assertEqual(other.requests, [])

    def test_missing_model_and_optional_key(self):
        cfg = self.cfg(chat_provider="ollama", chat_base_url=self.server.url)
        with self.assertRaisesRegex(cloud.PermanentError, "选择模型"):
            cloud.chat(cfg, "final", self.MESSAGES)
        self.server.replies["/chat/completions"] = chat_reply("ok")
        with (
            patch.dict(os.environ, OLLAMA_API_KEY=""),
            patch.object(cloud.subprocess, "run", return_value=Mock(returncode=44)),
        ):
            cfg["final_model"] = "local"
            self.assertEqual(cloud.chat(cfg, "final", self.MESSAGES), "ok")
        self.assertNotIn("Authorization", self.server.requests[-1]["headers"])

    def test_json_inside_a_code_block(self):
        self.assertEqual(cloud.parse_json('```json\n{"t": ["a"]}\n```'), {"t": ["a"]})
        self.assertEqual(cloud.parse_json('好的：{"t": []} 完成'), {"t": []})
        with self.assertRaises(ValueError):
            cloud.parse_json("没有")


class TestSpeech(Case):
    AUDIO = np.full(16000 * 2, 0.1, dtype=np.float32)

    def ask(self, name, path, reply, language="en", **extra):
        self.server.replies[path] = reply
        cfg = self.cfg(
            final_asr=name,
            live_asr=name,
            stt_base_url=self.server.url,
            vocabulary="Demo Co, <b>",
            **extra,
        )
        if name == "custom":
            cfg["stt_model"] = "m"
        return speech.transcribe(cfg, self.AUDIO, language), self.server.requests[-1]

    def test_xai(self):
        reply = {"text": "Hi.", "words": [{"text": "Hi.", "start": 0.1, "end": 0.5}]}
        words, sent = self.ask("xai", "/stt", reply)
        self.assertEqual(words, [{"text": "Hi.", "start": 0.1, "end": 0.5}])
        self.assertIn(b'name="keyterm"\r\n\r\nDemo Co', sent["body"])

    def test_openai_has_no_timestamps(self):
        words, sent = self.ask("openai", "/audio/transcriptions", {"text": "One two. Three?"})
        self.assertEqual([w["text"] for w in words], ["One two.", "Three?"])
        self.assertEqual((words[0]["start"], words[-1]["end"]), (0.0, 2.0))
        self.assertIn(b'name="languages[]"\r\n\r\nen', sent["body"])
        self.assertNotIn(b'name="language"', sent["body"])
        self.assertNotIn(b"<b>", sent["body"])  # 含尖括号时 OpenAI 会拒绝整个请求
        self.assertNotIn(b"timestamp_granularities", sent["body"])

    def test_whisper_style_services(self):
        segments = [{"text": " One.", "start": 0, "end": 1}, {"text": " Two.", "start": 1, "end": 2}]
        reply = {
            "text": "One. Two.",
            "segments": segments,
            "words": [{"word": "One", "start": 0, "end": 1}],
        }
        for name in ("groq", "custom"):
            words, sent = self.ask(name, "/audio/transcriptions", reply)
            self.assertEqual([w["text"].strip() for w in words], ["One.", "Two."])
            self.assertIn(b"verbose_json", sent["body"])
            self.assertIn(b'name="prompt"', sent["body"])
        only_words = {"text": "One", "words": [{"word": "One", "start": 0, "end": 1}]}
        self.assertEqual(self.ask("groq", "/audio/transcriptions", only_words)[0][0]["text"], "One")

    def test_mistral_keeps_timestamps(self):
        reply = {"text": "Oi.", "segments": [{"text": "Oi.", "start": 0, "end": 1}]}
        words, sent = self.ask("mistral", "/audio/transcriptions", reply)
        self.assertEqual(words[0]["end"], 1.0)
        self.assertNotIn(b'name="language"', sent["body"])
        self.assertIn(b'name="timestamp_granularities"\r\n\r\nsegment\r\n', sent["body"])
        self.assertIn(b'name="context_bias"\r\n\r\nDemo_Co\r\n', sent["body"])
        # 自己填了 3 代模型的，热词按原样带空格
        for model in ("voxtral-mini-transcribe-latest", "voxtral-small-transcribe-3-1"):
            sent = self.ask("mistral", "/audio/transcriptions", reply, stt_model=model)[1]
            self.assertIn(b'name="context_bias"\r\n\r\nDemo Co\r\n', sent["body"])

    def test_deepgram(self):
        def word(w, s, who):
            return {"word": w.lower(), "punctuated_word": w, "start": s, "end": s + 0.4, "speaker": who}

        best = {"transcript": "Hi. Yes.", "words": [word("Hi.", 0, 0), word("Yes.", 1, 1)]}
        reply = {"results": {"channels": [{"alternatives": [best]}]}}
        words, sent = self.ask("deepgram", "/listen", reply, language="auto", diarize=True)
        self.assertEqual([(w["text"], w["who"]) for w in words], [("Hi.", "0"), ("Yes.", "1")])
        query = parse_qs(sent["query"])
        self.assertEqual((query["language"], query["diarize_model"]), (["multi"], ["latest"]))
        self.assertEqual(sent["headers"]["Authorization"], "Token test-key")
        self.assertNotIn("diarize", self.ask("deepgram", "/listen", reply)[1]["query"])

    def test_elevenlabs(self):
        words = [
            {"text": "Hi", "type": "word", "start": 0, "end": 0.3, "speaker_id": "speaker_0"},
            {"text": " ", "type": "spacing", "start": 0.3, "end": 0.4, "speaker_id": "speaker_0"},
            {"text": "(laughs)", "type": "audio_event", "start": 0.5, "end": 1},
        ]
        reply = {"text": "Hi (laughs)", "words": words}
        out, sent = self.ask("elevenlabs", "/speech-to-text", reply, diarize=True)
        self.assertEqual(out, [{"text": "Hi", "start": 0.0, "end": 0.3, "who": "speaker_0"}])
        self.assertEqual(sent["headers"]["Xi-Api-Key"], "test-key")
        self.assertIn(b'name="diarize"\r\n\r\ntrue', sent["body"])

    def test_assemblyai(self):
        """先上传、再提交、再等结果。时间是毫秒。"""
        words = [
            {"text": "Hi.", "start": 100, "end": 400, "speaker": "A"},
            {"text": "Yes.", "start": 1000, "end": 1400, "speaker": "B"},
        ]
        self.server.replies["/upload"] = {"upload_url": "https://example.com/audio"}
        self.server.replies["/transcript/t1"] = [
            {"id": "t1", "status": "processing"},
            {"id": "t1", "status": "completed", "text": "Hi. Yes.", "words": words},
        ]
        queued = {"id": "t1", "status": "queued"}
        with patch.object(speech, "POLL", 0):
            out, _ = self.ask("assemblyai", "/transcript", queued, language="auto", diarize=True)
            self.assertEqual([(w["start"], w["who"]) for w in out], [(0.1, "A"), (1.0, "B")])
            job = next(r for r in self.server.requests if r["path"] == "/transcript")
            sent = json.loads(job["body"])
            self.assertEqual(sent["speech_models"], ["assemblyai-stt-3-7", "universal-2"])
            self.assertTrue(sent["language_detection"] and sent["speaker_labels"])
            self.assertEqual(job["headers"]["Authorization"], "test-key")
            # 整段没人说话时它报错，对我们来说就是没有字
            silent = {"id": "t1", "status": "error", "error": "File has no spoken audio."}
            self.assertEqual(self.ask("assemblyai", "/transcript", silent)[0], [])
            with self.assertRaises(ValueError):
                self.ask("assemblyai", "/transcript", {"id": "t1", "status": "error", "error": "x"})

    def test_soniox_joins_pieces_and_cleans_up(self):
        def token(piece, a, b, who="1"):
            return {"text": piece, "start_ms": a, "end_ms": b, "speaker": who}

        tokens = [
            token("Hel", 100, 200),
            token("lo", 200, 300),
            token(" there", 350, 500),
            token(".", 500, 520),
        ]
        tokens += [token(" ", 520, 520), token("O", 900, 950, "2"), token("K", 950, 990, "2")]
        tokens += [
            token("你", 1000, 1100, "2"),
            token("好", 1100, 1200, "2"),
            token("。", 1200, 1210, "2"),
        ]
        self.server.replies["/files"] = {"id": "f1"}
        self.server.replies["/transcriptions/t1"] = {"id": "t1", "status": "completed"}
        self.server.replies["/transcriptions/t1/transcript"] = {
            "text": "Hello there. OK你好。",
            "tokens": tokens,
        }
        with patch.object(speech, "POLL", 0):
            queued = {"id": "t1", "status": "queued"}
            out, _ = self.ask("soniox", "/transcriptions", queued, diarize=True)
        self.assertEqual([w["text"] for w in out], ["Hello", "there.", "OK", "你", "好。"])
        self.assertEqual(
            (out[0]["start"], out[0]["end"], out[1]["who"], out[2]["who"]), (0.1, 0.3, "1", "2")
        )
        job = json.loads(next(r for r in self.server.requests if r["path"] == "/transcriptions")["body"])
        self.assertEqual(
            (job["model"], job["file_id"], job["language_hints"]), ("stt-async-v6", "f1", ["en"])
        )
        self.assertEqual(job["context"]["terms"][0], "Demo Co")
        deleted = [r["path"] for r in self.server.requests if r["method"] == "DELETE"]
        self.assertEqual(deleted, ["/transcriptions/t1", "/files/f1"])  # 不把录音留在对方那里
        with self.assertRaises(ValueError):
            self.ask("soniox", "/transcriptions", {"id": "t1", "status": "error"})
        self.assertEqual(self.server.requests[-1]["path"], "/files/f1")  # 没认成也要删

    def test_gemini(self):
        def word(piece, a, b, i=None, j=None):
            place = {} if i is None else {"start_index": i, "end_index": j}
            return (
                {"type": "word_info", "text": piece, "speaker": "spk:0", "end_offset": b}
                | ({"start_offset": a} if a else {})
                | place
            )

        def reply(text, marks, status="completed"):
            content = [{"type": "text", "text": text, "annotations": marks}]
            return {"status": status, "steps": [{"type": "model_output", "content": content}]}

        # 词里不带标点时，按字节位置从全文里补回来
        text = "Olá, “você”? Sim."
        marks = [word("Olá", None, "0.400s", 0, 4), word("você", "0.5s", "0.9s", 9, 14)]
        marks.append(word("Sim", "1s", "1.200s", 19, 22))
        out, sent = self.ask("gemini", "/interactions", reply(text, marks), language="pt", diarize=True)
        self.assertEqual([w["text"] for w in out], ["Olá,", "“você”?", "Sim."])
        self.assertEqual((out[0]["start"], out[1]["end"], out[2]["who"]), (0.0, 0.9, "spk:0"))
        body = json.loads(sent["body"])
        settings = body["generation_config"]["transcription_config"]
        self.assertIs(body["store"], False)
        self.assertEqual(
            (settings["language_codes"], settings["mode"]["diarization_mode"]), (["pt-BR"], "speaker")
        )
        self.assertEqual(sent["headers"]["X-Goog-Api-Key"], "test-key")
        out, _ = self.ask(
            "gemini",
            "/interactions",
            reply("Hello world", [word("Hello", "0s", "1s"), word("world", "1s", "2s")]),
        )
        self.assertEqual([w["text"] for w in out], ["Hello", "world"])
        self.assertEqual(
            self.ask("gemini", "/interactions", {"status": "completed", "steps": []})[0], []
        )
        out, _ = self.ask("gemini", "/interactions", reply("One. Two.", []))
        self.assertEqual([w["text"] for w in out], ["One.", "Two."])  # 没给时间就按字数摊
        with self.assertRaises(ValueError):
            self.ask("gemini", "/interactions", reply("half", [], "incomplete"))

    def test_qwen(self):
        out, sent = self.ask("qwen", "/chat/completions", chat_reply("你好。再见。"), language="zh")
        self.assertEqual([w["text"] for w in out], ["你好。", "再见。"])
        body = json.loads(sent["body"])
        self.assertEqual(body["asr_options"]["language"], "zh")
        audio = body["messages"][-1]["content"][0]["input_audio"]["data"]
        self.assertTrue(audio.startswith("data:audio/wav;base64,"))

    def test_on_this_mac(self):
        """真正的小程序只能在 macOS 26 以上跑，这里用脚本代替，只查参数、返回值和出错时的说法。"""
        with tempfile.TemporaryDirectory() as folder:
            tool = Path(folder, "tool")
            tool.write_text(
                f"#!{sys.executable} -IB\n"
                "import json, os, sys, wave\n"
                "if sys.argv[1] == 'list': print(json.dumps({'languages': {'en': 'installed', 'pt': 'supported'}})); sys.exit()\n"
                "if sys.argv[1] == 'install': print('{\"progress\":0.5}'); print('{\"status\":\"installed\"}'); sys.exit()\n"
                "if sys.argv[2] == 'th': sys.exit(3)\n"
                "if sys.argv[2] == 'pt': sys.exit(4)\n"
                "n = wave.open(sys.argv[3]).getnframes()\n"
                "print(json.dumps({'words': [{'text': os.environ['MEETING_VOCAB'], 'start': 0, 'end': n / 16000}]}))\n"
            )
            tool.chmod(0o755)
            cfg = {**config.DEFAULT_CONFIG, "final_asr": "system", "vocabulary": "Demo, Acme"}
            sound = np.zeros(SR, dtype=np.float32)
            with (
                patch.dict(os.environ, {"MEETING_SPEECH_TOOL": str(tool)}),
                patch.object(system.platform, "mac_ver", return_value=("26.1", (), "")) as version,
            ):
                self.assertEqual(
                    speech.transcribe(cfg, sound, "en"),
                    [{"text": "Demo, Acme", "start": 0.0, "end": 1.0}],
                )
                with self.assertRaisesRegex(config.UserError, "还没下载葡萄牙语语音包"):
                    speech.transcribe(cfg, sound, "pt")
                with self.assertRaisesRegex(config.UserError, "不支持泰语"):
                    speech.transcribe(cfg, sound, "th")
                self.assertEqual(
                    [system.ready(x) for x in ("en", "pt", "th", "auto")], [True, False, False, True]
                )
                progress = Mock()
                system.install("pt", progress)
                progress.assert_called_once_with("running", "下载葡萄牙语语音包 50%")
                version.return_value = ("15.7", (), "")
                self.assertFalse(system.ready("en"))
                with self.assertRaisesRegex(config.UserError, "macOS 26"):
                    speech.transcribe(cfg, sound, "en")
        with patch.dict(os.environ, {"MEETING_SPEECH_TOOL": "/nonexistent"}):
            self.assertIsNone(system.tool())

    def test_missed_speech_is_tried_in_other_languages(self):
        """说的不是所选语言时系统什么都不给。把握大的补上，杂音不能当成话。"""
        sound = np.random.default_rng(0).normal(0, 0.0005, 30 * SR).astype(np.float32)
        for a in (2, 12, 22):  # 三处有声音，各 3 秒
            sound[a * SR : (a + 3) * SR] *= 200
        tries = []

        def tool(samples, language, vocabulary, timeout):
            if language != "auto":
                return {"words": [{"text": "Hello", "start": 2.1, "end": 4.9}]}
            tries.append(len(samples) / SR)
            sure = 0.95 if len(tries) == 1 else 0.58
            return {"sure": sure, "words": [{"text": "今天先到这里", "start": 0.2, "end": 2.0}]}

        with patch.object(system, "_file", tool):
            out = system.transcribe(sound, "en")
        self.assertEqual([w["text"] for w in out], ["Hello", "今天先到这里"])
        self.assertAlmostEqual(out[1]["start"], 12, delta=0.3)
        self.assertEqual(len(tries), 2)
        self.assertTrue(all(3 <= t <= 4 for t in tries))  # 只送没认出来的那几秒

        def foreign(samples, language, vocabulary, timeout):
            if language != "auto":
                return {"words": [{"text": "Bung", "start": 2.1, "end": 4.9, "sure": 0.3}]}
            words = [{"text": "Bom dia", "start": 0.2, "end": 3, "sure": 0.9}]
            return {"sure": 0.95, "language": "pt", "scores": {"en": 0.3, "pt": 0.95}, "words": words}

        with patch.object(system, "_file", foreign):  # 把握低的是乱拼出来的，也要换掉
            self.assertEqual([w["text"] for w in system.transcribe(sound, "en")], ["Bom dia"] * 3)
        with patch.object(system, "_file", side_effect=[{"words": []}, OSError()]):
            self.assertEqual(system.transcribe(sound, "en"), [])  # 再试一次失败不影响原来的结果

    def test_neighbours_in_different_languages(self):
        """挨着的两句不是同一种语言：先一起认，没听懂的那句再单独认。"""
        sound = np.random.default_rng(0).normal(0, 0.0005, 10 * SR).astype(np.float32)
        for a in (1, 5):
            sound[a * SR : (a + 3) * SR] *= 200
        asked = []

        def tool(samples, language, vocabulary, timeout):
            seconds = len(samples) / SR
            if language != "auto":
                return {"words": []}
            asked.append(round(seconds))
            words = [{"text": "Bom dia", "start": 0.2, "end": 3, "sure": 0.9}]
            if seconds > 5:  # 整段按葡语认，后一句只有一个没把握的词
                words.append({"text": "Chi", "start": 4.3, "end": 5, "sure": 0.2})
                return {"sure": 0.9, "language": "pt", "words": words}
            return {"sure": 0.97, "language": "zh", "words": [{**words[0], "text": "等一下再说"}]}

        with patch.object(system, "_file", tool):
            self.assertEqual(
                [w["text"] for w in system.transcribe(sound, "en")], ["Bom dia", "等一下再说"]
            )
        self.assertEqual(asked, [7, 3])

    def test_no_word_falls_between_sentences(self):
        """系统给的时间不准，词可能从停顿里开始。换语言时一个词都不能丢。"""
        sound = np.random.default_rng(0).normal(0, 0.0005, 12 * SR).astype(np.float32)
        for a in (1, 6):  # 1 到 4 秒、6 到 9 秒有声音
            sound[a * SR : (a + 3) * SR] *= 200
        times = [
            ("Bom", 1.0, 2.0),
            ("dia.", 2.0, 5.6),
            ("Vocês", 5.0, 7.0),
            ("podem", 7.0, 9.0),
            ("sim", 9.4, 9.6),
        ]

        def tool(samples, language, vocabulary, timeout):
            if language != "auto":
                return {"words": [{"text": "Bung", "start": 1.5, "end": 3, "sure": 0.3}]}
            offset = 1 - (len(samples) / SR - 8) / 2  # 送去的那一段前后各留了一点
            words = [
                {"text": t, "start": a - offset, "end": b - offset, "sure": 0.9} for t, a, b in times
            ]
            return {"sure": 0.95, "language": "pt", "scores": {"en": 0.3, "pt": 0.95}, "words": words}

        with patch.object(system, "_file", tool):
            self.assertEqual(
                [w["text"] for w in system.transcribe(sound, "en")], [t for t, _, _ in times]
            )
        regions = [(1, 4), (6, 9)]
        for start, end, wanted in [
            (0.2, 0.5, 0),
            (3.9, 8, 0),
            (4.2, 4.5, 0),
            (5.5, 5.8, 1),
            (4.5, 6.2, 1),
            (9.5, 10, 1),
        ]:
            self.assertEqual(system._owner({"start": start, "end": end}, regions), wanted, (start, end))

    def test_unclear_voice_is_not_checked_forever(self):
        """语言没错、只是声音差时，查几次就够了，不能每句都再认一遍。"""
        sound = np.random.default_rng(0).normal(0, 0.0005, 100 * SR).astype(np.float32)
        starts = range(2, 98, 8)
        for a in starts:
            sound[a * SR : (a + 3) * SR] *= 200
        tries = []

        def tool(samples, language, vocabulary, timeout):
            if language != "auto":
                return {
                    "words": [{"text": "word", "start": a, "end": a + 3, "sure": 0.7} for a in starts]
                }
            tries.append(1)
            return {
                "sure": 0.72,
                "language": "en",
                "words": [{"text": "word", "start": 0, "end": 3, "sure": 0.72}],
            }

        with patch.object(system, "_file", tool):
            self.assertEqual(len(system.transcribe(sound, "en")), len(starts))
        self.assertEqual(len(tries), system.TRUST)

    def test_silence_is_blank_and_broken_reply_is_an_error(self):
        self.assertEqual(self.ask("openai", "/audio/transcriptions", {"text": ""})[0], [])
        self.assertEqual(self.ask("groq", "/audio/transcriptions", {"text": " ", "segments": []})[0], [])
        for name, path in (("openai", "/audio/transcriptions"), ("xai", "/stt")):
            with self.assertRaises(ValueError):
                self.ask(name, path, {})
        with self.assertRaises(ValueError):
            self.ask("deepgram", "/listen", {"results": {}})

    def test_check_and_model_list(self):
        self.server.replies["/models"] = {"data": [{"id": "models/b"}, {"id": "a"}]}
        self.assertEqual(library.models("chat", "gemini", self.server.url), ["a", "b"])
        self.server.replies["/chat/completions"] = chat_reply("你好")
        result = library.check("chat", "openai", self.server.url)
        self.assertIn("gpt-6-luna", result["message"])
        self.server.replies["/audio/transcriptions"] = {"text": ""}
        self.assertIn("可以用", library.check("speech", "openai", self.server.url)["message"])
        for status, words in (
            (401, "不认这个密钥"),
            (404, "找不到这个模型"),
            (429, "太频繁"),
            (402, "余额"),
        ):
            self.server.replies["/chat/completions"] = (status, {})
            with self.assertRaisesRegex(config.UserError, words):
                library.check("chat", "openai", self.server.url)


class TestText(unittest.TestCase):
    def test_spacing(self):
        def join(*parts):
            return text.join_words([{"text": p} for p in parts])

        self.assertEqual(join("你", "好", "，", "Hearlate", "很", "好", "。"), "你好， Hearlate 很好。")
        self.assertEqual(join("こん", "にちは"), "こんにちは")
        self.assertEqual(join("안녕", "하세요"), "안녕 하세요")
        self.assertEqual(join("It", "is", "5", "%", "."), "It is 5%.")

    def test_speaker_change_starts_a_new_segment(self):
        words = [
            {"text": "yes", "start": 0, "end": 0.3, "who": "a"},
            {"text": "no", "start": 0.4, "end": 0.6, "who": "b"},
        ]
        self.assertEqual([s["who"] for s in text.words_to_segments(words)], ["a", "b"])

    def test_spread_sentences(self):
        out = speech.spread("价格是 3.5 元。可以吗？好", 10)
        self.assertEqual([s["text"] for s in out], ["价格是 3.5 元。", "可以吗？", "好"])
        self.assertAlmostEqual(out[-1]["end"], 10)


if __name__ == "__main__":
    unittest.main()
