import json
import os
import sys
import tempfile
import unittest
import wave
import zipfile
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import numpy as np

from meeting_translate import archive, cloud, config, local, playback, speech, translation
from meeting_translate import audio as pcm
from meeting_translate import pipeline as f
from meeting_translate import quality as q
from meeting_translate import text as sentences
from meeting_translate import transcription as stt


def wav(path, sec, seed=3, interrupted=False):
    data = np.random.default_rng(seed).integers(-1600, 1600, 16000 * sec, dtype="<i2").tobytes()
    with wave.open(str(path), "wb") as h:
        h.setparams((1, 2, 16000, 0, "NONE", "NONE"))
        h.writeframes(b"" if interrupted else data)
    if interrupted:
        with path.open("ab") as h:
            h.write(data)


def decode(data):
    """用系统工具解回 16 kHz PCM，返回（采样点，声道）。"""
    with tempfile.TemporaryDirectory() as folder:
        source, target = Path(folder, "in.m4a"), Path(folder, "out.wav")
        source.write_bytes(data)
        cloud.subprocess.run(
            [pcm.AFCONVERT, "-f", "WAVE", "-d", "LEI16@16000", str(source), str(target)], check=True
        )
        with wave.open(str(target)) as h:
            return np.frombuffer(h.readframes(h.getnframes()), "<i2").reshape(-1, h.getnchannels())


class TestMeeting(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        root = Path(tmp.name)
        self.rec = root / "record"
        self.rec.mkdir()
        self.out = root / "out"
        self.cfg = dict(config.DEFAULT_CONFIG, language="zh")
        (self.rec / "meta.json").write_text(
            json.dumps(
                dict(
                    started="2024-01-02T00:00:00Z",
                    name="test",
                    language="en",
                    vocabulary="Demo, Milestone",
                    cloud_unavailable=True,
                )
            )
        )
        wav(self.rec / "system.wav", 6, interrupted=True)
        wav(self.rec / "mic.wav", 2, seed=4)
        self.net = Mock(side_effect=TimeoutError)
        self.local = Mock(return_value=[{"start": 0.0, "end": 1.0, "text": "Hello 20 kg"}])
        self.chat = Mock()
        self.chat.side_effect = lambda *a, **kw: (
            "## 讨论了什么\n- [00:00] 价格\n- [00:55] 其他"
            if kw.get("thinking")
            else '{"t":["20公斤","20公斤"]}'
        )
        for patcher in [
            patch.dict(
                os.environ,
                MEETING_HOME=str(root),
                MEETING_UI_LANG="zh-Hans",
                MEETING_KEEP_RAW="1",
                MEETING_OUTPUT_DIR=str(self.out),
            ),
            patch.object(config, "load_config", lambda: dict(self.cfg)),
            patch.object(speech, "transcribe", self.net),
            patch.object(cloud, "chat", self.chat),
            patch.multiple(
                local,
                whisper=self.local,
                model_path=Mock(return_value="model"),
                installed=Mock(return_value=True),
            ),
            patch.object(f, "log", Mock()),
            patch.object(stt, "log", Mock()),
            patch.object(translation, "log", Mock()),
        ]:
            patcher.start()
            self.addCleanup(patcher.stop)

    def test_interrupted_header(self):
        self.assertEqual(len(pcm.read_wav(self.rec / "system.wav")), 96000)
        self.assertEqual((self.rec / "system.wav").read_bytes()[40:44], bytes(4))

    def test_probe_retry_and_archive(self):
        self.chat.side_effect = [
            ValueError(),
            ValueError(),
            "20公斤",
            TimeoutError(),
            "## 讨论\n- [00:00] 价格",
        ]
        self.assertEqual(f.main(str(self.rec)), 1)
        self.net.assert_called_once()
        self.assertEqual(self.net.call_args.kwargs["timeout"], stt.PROBE_TIMEOUT)
        self.assertEqual(self.local.call_count, 2)
        self.assertEqual(self.local.call_args.args[1], "en")
        self.assertIn("Milestone", self.local.call_args.args[2])
        state = Path(f.status_path(str(self.rec)))
        self.assertEqual(json.loads(state.read_text())["state"], "failed")
        folder = Path(json.loads(state.read_text())["folder"])
        self.assertIn("翻译待补", (folder / "全文.txt").read_text())
        # 上次翻好的一句不重复翻译，只补缺的那句
        self.chat.side_effect = ['{"t":["20公斤"]}', "## 讨论\n- [00:00] 价格\n- [00:55] 其他"]
        self.assertEqual(f.main(str(self.rec)), 0)
        self.assertEqual(json.loads(state.read_text())["state"], "done")
        self.assertEqual(len(list(self.out.iterdir())), 1)
        self.assertNotIn("翻译失败", (folder / "全文.txt").read_text())
        for name in ("会议纪要.docx", "全文_原文与中文.docx"):
            with zipfile.ZipFile(folder / name) as z:
                self.assertIsNone(z.testzip())
                self.assertIn("00:00", z.read("word/document.xml").decode())
        html = (folder / "会议回听.html").read_text()
        self.assertIn("时间待核实", html)
        self.assertIn('data-sec="0"', html)
        self.assertNotIn('data-sec="55"', html)
        self.assertTrue((folder / "录音.m4a").is_file())
        self.assertTrue((self.rec / "system.wav").exists())

    def test_nothing_understood(self):
        self.local.return_value = [dict(start=0.0, end=5.0, text=local.UNCLEAR, unclear=True)]
        self.assertEqual(f.main(str(self.rec)), 1)
        self.chat.assert_not_called()
        self.assertIn("没听清", json.loads(Path(f.status_path(str(self.rec))).read_text())["message"])
        self.assertTrue((self.rec / "system.wav").exists())
        self.assertFalse(self.out.exists())

    def test_without_local_recognition(self):
        """没装本机识别：断网时留住录音并说明原因，联网后重来能整理完。"""
        self.cfg["output_dir"] = str(self.out)
        state = Path(f.status_path(str(self.rec)))
        with patch.object(local, "installed", return_value=False):
            with self.assertRaises(config.UserError) as caught:
                f.main(str(self.rec))
            self.assertIn("检查网络", str(caught.exception))
            self.net.side_effect = [cloud.MissingKeyError("x")]
            with self.assertRaisesRegex(config.UserError, "还没填 xAI Grok 的密钥"):
                f.main(str(self.rec))
            self.chat.assert_not_called()
            self.assertTrue((self.rec / "system.wav").exists())
            self.net.side_effect = None
            self.net.return_value = [{"text": "Hello.", "start": 0.0, "end": 1.0}]
            self.assertEqual(f.main(str(self.rec)), 0)
        self.assertEqual(json.loads(state.read_text())["state"], "done")
        self.local.assert_not_called()

    def test_people_around_one_microphone(self):
        """线下会议：麦克风里有好几个人，要区分发言人，不能都算成「我」。"""
        meta = json.loads((self.rec / "meta.json").read_text())
        meta.update(source="room", cloud_unavailable=False)
        (self.rec / "meta.json").write_text(json.dumps(meta))
        self.cfg.update(final_asr="deepgram", diarize=False)
        words = [
            {"text": "Hello.", "start": 0.0, "end": 0.5, "who": "a"},
            {"text": "Hi.", "start": 1.0, "end": 1.5, "who": "b"},
        ]
        asked = []

        def net(cfg, audio, language, timeout):
            asked.append(cfg["diarize"])
            return [dict(w) for w in words]

        self.chat.side_effect = lambda *a, **kw: (
            "## 讨论了什么\n- [00:00] 价格" if kw.get("thinking") else '{"t":["好","好"]}'
        )
        silent = np.zeros(6 * 16000, dtype="<i2")
        with wave.open(str(self.rec / "system.wav"), "wb") as w:
            w.setparams((1, 2, 16000, 0, "NONE", "NONE"))
            w.writeframes(silent.tobytes())
        with patch.object(speech, "transcribe", net):
            self.assertEqual(f.main(str(self.rec)), 0)
        self.assertEqual(asked, [True])  # 没打开「区分发言人」也要分，电脑那一路没声音就不上传
        [folder] = self.out.iterdir()
        meeting = json.loads((folder / "会议数据.json").read_text())
        self.assertEqual([p["speaker"] for p in meeting["paragraphs"]], ["发言人 1", "发言人 2"])
        self.assertEqual(meeting["source"], "room")

    def test_room_with_people_online(self):
        """一半人在现场、一半人在线上：两边分开叫。"""
        meta = json.loads((self.rec / "meta.json").read_text())
        meta.update(source="room", cloud_unavailable=False)
        (self.rec / "meta.json").write_text(json.dumps(meta))
        net = Mock(return_value=[{"text": "Hello.", "start": 0.0, "end": 0.5}])
        with patch.object(speech, "transcribe", net):
            f.main(str(self.rec))
        [folder] = self.out.iterdir()
        meeting = json.loads((folder / "会议数据.json").read_text())
        self.assertEqual({p["speaker"] for p in meeting["paragraphs"]}, {"对方", "现场"})

    def test_missing_track(self):
        for missing, kept in (("mic", 1), ("system", 0)):
            wav(self.rec / "mic.wav", 2)
            wav(self.rec / "system.wav", 6)
            (self.rec / (missing + ".wav")).unlink()
            x = self.exported()
            self.assertGreater(np.abs(x[:, kept]).max(), 1000)
            self.assertLess(np.abs(x[:, 1 - kept]).max(), 50)  # 缺的一路是静音

    def exported(self):
        out = self.rec / "a & b.m4a"  # 存档目录由用户指定，可能带特殊字符
        archive.export_audio(str(self.rec), str(out))
        self.assertEqual([p.name for p in self.rec.iterdir() if p.name.startswith(".audio-")], [])
        return decode(out.read_bytes())

    def test_exported_tracks_stay_aligned(self):
        """左声道是麦克风，右声道是系统声音。同一时刻的声音在成品里还在同一时刻。"""
        for name, second, length in (("mic", 2, 4), ("system", 7, 9)):
            x = np.zeros(16000 * length, "<i2")
            x[16000 * second : 16000 * second + 320] = 12000
            with wave.open(str(self.rec / (name + ".wav")), "wb") as h:
                h.setparams((1, 2, 16000, 0, "NONE", "NONE"))
                h.writeframes(x.tobytes())
        x = np.abs(self.exported())
        self.assertAlmostEqual(len(x) / 16000, 9, delta=0.05)
        for channel, second in ((0, 2), (1, 7)):
            self.assertAlmostEqual(int(x[:, channel].argmax()) / 16000, second, delta=0.05)

    def test_near_speech(self):
        rng = np.random.default_rng(42)
        x = rng.normal(0, 0.08, 160000).astype("f")
        voice = rng.normal(0, 0.05, len(x)).astype("f")
        z, ev = q.reduce_echo(voice, x)
        self.assertTrue(np.array_equal(z, voice))
        echo = np.roll(x, 1024) * 0.8
        z, ev = q.reduce_echo(voice + echo, x)
        self.assertGreater(len(ev), 5)
        self.assertTrue(np.linalg.norm(z - voice) < 0.7 * np.linalg.norm(echo))
        self.assertGreater(np.dot(z, voice) / np.dot(voice, voice), 0.9)

    def test_cross_sentence(self):
        text = "this is a long sequence of duplicated words"
        mine = [dict(text=text + " plus a reply", start=0, end=2)]
        theirs = [
            dict(text="this is a long", start=0, end=1),
            dict(text="sequence of duplicated words", start=1, end=2),
        ]
        self.assertEqual(q.filter_speakers(mine, theirs, [])[0]["text"], mine[0]["text"])
        kept = q.filter_speakers(mine, theirs, [(0, 2, 0.05, 0.55)])
        self.assertEqual(kept[0]["text"], "plus a reply")
        self.assertTrue(kept[0]["uncertain"])

    def test_check_numbers_and_time(self):
        self.assertEqual(q.warnings(dict(text="12,5 kg", zh="12.5公斤")), "")
        self.assertIn("数字待核实", q.warnings(dict(text="12,5 kg", zh="125公斤")))
        self.assertIn("单位或币种待核实", q.warnings(dict(text="R$ 12,50/kg", zh="每公斤 12.50 美元")))
        page = playback.page(
            {
                "name": "<title>",
                "summary": "## 问题\n- [1:02:03] test",
                "paragraphs": [dict(text="<script> {{title}}", speaker="我", start=0)],
            }
        )
        self.assertIn("{{title}}", page)
        self.assertIn('data-sec="3723"', page)
        self.assertIn("&lt;script&gt;", page)


class TestCloudPieces(unittest.TestCase):
    """会后分段认字：哪段失败补哪段，连续失败才整场改用本机。各段长 1、2、3 秒，靠长度认出是哪段。"""

    WORDS = [{"text": "olá.", "start": 0.0, "end": 0.5}]

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "mic.wav"
        wav(self.path, 6)
        self.cfg = dict(config.DEFAULT_CONFIG, echo_reduction=False)
        self.state = stt.RecognitionState()
        self.has_local = True
        self.plan = {}  # 段长 -> 每次调用的结果，用完后都算成功
        self.calls = []
        self.local = Mock(
            side_effect=lambda engine, audio, regions, *a: [
                dict(text="local", speaker="我", start=x, end=y) for x, y in regions
            ]
        )

        def net(cfg, audio, language, timeout):
            n = len(audio) // 16000
            self.calls.append((n, timeout))
            r = (self.plan.get(n) or [self.WORDS]).pop(0) if self.plan.get(n) else self.WORDS
            if isinstance(r, Exception):
                raise r
            return r

        for patcher in [
            patch.dict(os.environ, MEETING_UI_LANG="zh-Hans"),
            patch.object(speech, "transcribe", net),
            patch.object(local, "installed", lambda: self.has_local),
            patch.object(pcm, "speech_regions", lambda a: [(0.0, 1.0), (1.0, 3.0), (3.0, 6.0)]),
            patch.multiple(
                stt,
                split_pieces=lambda a, r: list(r),
                local_regions=self.local,
                log=Mock(),
                RETRY_WAIT=0,
            ),
        ]:
            patcher.start()
            self.addCleanup(patcher.stop)

    def run_channel(self):
        return stt.transcribe_channel(self.cfg, str(self.path), "pt", "我", Mock(), self.state)

    def counts(self):
        return {n: sum(c[0] == n for c in self.calls) for n in (1, 2, 3)}

    def local_regions(self):
        return self.local.call_args.args[2]

    def test_system_recognition_covers_when_whisper_is_missing(self):
        self.has_local = False
        self.plan = {2: [TimeoutError(), TimeoutError()]}
        with patch.object(stt.system, "ready", return_value=True) as ready:
            out = self.run_channel()
        ready.assert_called_once_with("pt")
        self.assertEqual([s["text"] for s in out], ["olá.", "local", "olá."])
        self.assertEqual(self.local.call_args.args[0], "system")
        self.assertEqual(self.state.engines, {"cloud", "system"})

    def test_mostly_blank_track_is_reported(self):
        self.plan = {3: [[]], 2: [[]]}  # 云端说这两段没有字：留空，不用本机补
        self.assertEqual([s["text"] for s in self.run_channel()], ["olá."])
        self.local.assert_not_called()
        self.assertEqual(self.state.blank, {"我": (5.0, 6.0)})
        self.assertEqual(self.state.warning(), "")  # 几秒钟的不用说
        self.state.blank = {"对方": (70, 1000), "我": (150, 200)}
        self.assertTrue(self.state.warning().startswith("我有 2 分钟有声音但没认出字，"))

    def test_one_piece_fails_only_that_piece_local(self):
        self.plan = {2: [TimeoutError(), TimeoutError()]}
        out = self.run_channel()
        self.assertEqual(self.counts(), {1: 1, 2: 2, 3: 1})
        self.assertEqual(self.local_regions(), [(1.0, 3.0)])
        self.assertEqual([s["text"] for s in out], ["olá.", "local", "olá."])
        self.assertFalse(self.state.offline)
        self.assertEqual(self.state.engines, {"cloud", "whisper"})
        self.assertTrue(all(t == stt.CLOUD_TIMEOUT for _, t in self.calls))
        self.run_channel()  # 重新整理时只补没认成的那段
        self.assertEqual(self.counts(), {1: 1, 2: 3, 3: 1})

    def test_retry_recovers(self):
        self.plan = {3: [ConnectionResetError()]}
        self.run_channel()
        self.assertEqual(self.counts(), {1: 1, 2: 1, 3: 2})
        self.local.assert_not_called()

    def test_all_blip_at_once_recovers(self):
        self.plan = {n: [TimeoutError()] for n in (1, 2, 3)}
        self.run_channel()
        self.local.assert_not_called()

    def test_repeated_failure_goes_local(self):
        self.plan = {n: [TimeoutError()] * 9 for n in (1, 2, 3)}
        self.run_channel()
        self.assertTrue(self.state.offline)
        self.assertEqual(self.local_regions(), [(0.0, 1.0), (1.0, 3.0), (3.0, 6.0)])
        before = len(self.calls)
        self.run_channel()  # 另一路不再等云端
        self.assertEqual(len(self.calls), before)

    def test_going_offline_keeps_pieces_already_recognized(self):
        """第一次认好两段，其中一段云端说没有字。重来时另一路先断了网，也只补没认成的那段。"""
        self.has_local = False
        self.plan = {1: [[]], 2: [TimeoutError(), TimeoutError()]}
        with self.assertRaises(config.UserError):
            self.run_channel()
        self.has_local, self.state, self.calls = True, stt.RecognitionState(offline=True), []
        out = self.run_channel()
        self.assertEqual(self.calls, [])
        self.assertEqual(self.local_regions(), [(1.0, 3.0)])
        self.assertEqual([(s["start"], s["text"]) for s in out], [(1.0, "local"), (3.0, "olá.")])

    def test_no_speech_is_left_blank(self):
        self.plan = {2: [[]]}
        out = self.run_channel()
        self.assertEqual(self.counts(), {1: 1, 2: 1, 3: 1})  # 不重试
        self.local.assert_not_called()
        self.assertEqual([s["start"] for s in out], [0.0, 3.0])

    def test_whole_channel_blank(self):
        self.plan = {n: [[]] for n in (1, 2, 3)}
        self.assertEqual(self.run_channel(), [])
        self.local.assert_not_called()
        self.assertFalse(self.state.offline)

    def test_blank_and_timeout_together(self):
        self.plan = {1: [[]], 2: [TimeoutError(), TimeoutError()]}
        out = self.run_channel()
        self.assertEqual(self.local_regions(), [(1.0, 3.0)])  # 只补超时的那段
        self.assertEqual([s["text"] for s in out], ["local", "olá."])

    def test_broken_reply_still_goes_local(self):
        self.plan = {3: [ValueError(), ValueError()]}
        self.run_channel()
        self.assertEqual(self.counts(), {1: 1, 2: 1, 3: 2})
        self.assertEqual(self.local_regions(), [(3.0, 6.0)])

    def test_blank_probe(self):
        self.state.probe = True
        self.plan = {1: [[]]}
        self.run_channel()
        self.assertEqual(self.counts(), {1: 1, 2: 1, 3: 1})
        self.local.assert_not_called()

    def test_rejected_piece_is_not_retried(self):
        self.plan = {2: [cloud.PermanentError("HTTP 400")]}
        self.run_channel()
        self.assertEqual(self.counts(), {1: 1, 2: 1, 3: 1})
        self.assertEqual(self.local_regions(), [(1.0, 3.0)])

    def test_changed_settings_are_not_reused(self):
        self.run_channel()
        self.cfg["vocabulary"] = "Demo"
        self.run_channel()
        self.assertEqual(self.counts(), {1: 2, 2: 2, 3: 2})

    def test_damaged_cache_is_ignored(self):
        for text in ("{", "[]"):
            self.path.with_name("recognized.json").write_text(text)
            self.assertEqual(len(self.run_channel()), 3)
        self.assertEqual(self.counts(), {1: 2, 2: 2, 3: 2})

    def test_cloud_only_resumes_after_network_failure(self):
        self.has_local = False
        self.plan = {2: [TimeoutError(), TimeoutError()]}
        with self.assertRaisesRegex(config.UserError, "检查网络"):
            self.run_channel()
        self.assertEqual([s["text"] for s in self.run_channel()], ["olá."] * 3)
        self.assertEqual(self.counts(), {1: 1, 2: 3, 3: 1})
        self.local.assert_not_called()

    def test_cloud_only_bad_piece_does_not_block_meeting(self):
        self.has_local = False
        for errors in ([ValueError(), ValueError()], [cloud.PermanentError("x", 413)]):
            self.path.with_name("recognized.json").unlink(missing_ok=True)
            self.plan = {2: errors}
            out = self.run_channel()
            self.assertEqual([s["text"] for s in out], ["olá.", local.UNCLEAR, "olá."])
            self.assertTrue(out[1]["unclear"])

    def test_cloud_only_all_bad_replies(self):
        """全是坏结果也不能卡死：两路都照常试，先探一段时也一样。"""
        self.has_local = False
        for probe in (False, True):
            self.state = stt.RecognitionState(probe=probe)
            self.plan = {n: [ValueError()] * (1 if probe and n == 1 else 2) for n in (1, 2)}
            self.plan[3] = [self.WORDS]
            with patch.object(stt, "GIVE_UP_AFTER", 3):
                out = self.run_channel()
            self.assertEqual([bool(s.get("unclear")) for s in out], [True, True, False])
            self.assertFalse(self.state.offline)
            self.path.with_name("recognized.json").unlink()

    def test_cloud_only_rejected_key_stops(self):
        self.has_local = False
        self.plan = {n: [cloud.PermanentError("x", 400)] for n in (1, 2, 3)}
        with self.assertRaisesRegex(config.UserError, "HTTP 400.*检查密钥"):
            self.run_channel()

    def test_local_only_needs_component(self):
        self.has_local = False
        self.cfg["final_asr"] = "whisper"
        with self.assertRaisesRegex(config.UserError, "还没安装本机识别"):
            self.run_channel()
        self.assertEqual(self.calls, [])

    def test_probe(self):
        self.state.probe = True
        self.run_channel()
        self.assertEqual(self.calls[0], (1, stt.PROBE_TIMEOUT))
        self.assertEqual(self.counts(), {1: 1, 2: 1, 3: 1})
        self.local.assert_not_called()


class TestUpload(unittest.TestCase):
    REPLY = b'{"words":[{"text":"oi","start":0,"end":1}]}'

    def send(self, reply=REPLY, expect="oi"):
        sent = []

        class Reply:
            def __enter__(self):
                return self

            def __exit__(self, *a):
                pass

            def read(self, *a):
                return reply

        def urlopen(req, timeout):
            sent.append((req, timeout))
            return Reply()

        t = np.arange(16000 * 30) / 16000
        audio = (0.3 * np.sin(2 * np.pi * 220 * t)).astype("f")
        with (
            patch.dict(os.environ, XAI_API_KEY="offline-test"),
            patch.object(cloud._opener, "open", urlopen),
            patch.object(speech, "log", Mock()),
        ):
            words = speech.transcribe(dict(config.DEFAULT_CONFIG), audio, "pt")
        self.assertEqual(" ".join(w["text"] for w in words), expect)
        self.assertEqual(sent[0][1], 120)
        return sent[0][0].data

    def test_compressed(self):
        body = self.send()
        self.assertLess(len(body), 200_000)  # 同样 30 秒的 WAV 是 960 KB
        self.assertIn(b'filename="audio.m4a"', body)
        payload = body[body.index(b"ftyp") - 4 : body.rindex(b"\r\n--")]
        self.assertAlmostEqual(len(decode(payload)) / 16000, 30, delta=0.05)  # 时长不变，时间才对得上

    def test_empty_reply_versus_broken_reply(self):
        self.send(b'{"text":"","language":"","duration":12.94}', "")  # 明确无语音
        self.send(b'{"text":" ","words":[]}', "")
        for broken in (
            b"{}",
            b'{"text":"bom dia"}',
            b'{"text":"bom dia","words":[]}',
            b'{"words":[{"text":"yes"}]}',
            b'{"text":',
        ):
            with self.assertRaises(ValueError):
                self.send(broken)

    def test_falls_back_to_wav(self):
        with patch.object(speech, "AFCONVERT", "/missing/afconvert"):
            body = self.send()
        self.assertIn(b'filename="audio.wav"', body)
        self.assertGreater(len(body), 960_000)


class TestLocalNoise(unittest.TestCase):
    """用模拟片段检查噪声过滤和短句复核。"""

    VOCAB = "planning, demo, overview, milestone, review. "

    def judge(self, text, sure, ratio=0.4):
        return local.judge(
            dict(text=text, avg_logprob=sure, compression_ratio=ratio, no_speech_prob=0.0), self.VOCAB
        )

    def test_made_up(self):
        for text, sure in [
            ("No.", -1.32),
            ("E aí", -0.68),
            ("E aí?", -0.94),
            ("Wow.", -0.49),
            ("Thank you.", -0.52),
            ("Tchau.", -0.80),
            ("Então...", -0.96),
            ("Garbled.", -1.45),
            ("A CIDADE NO BRASIL", -0.2),
            ("Legenda Equipe Local", -0.44),
            ("Sample, demo, overview, milestone, review.", -0.96),
        ]:
            self.assertEqual(self.judge(text, sure), "drop", text)
        self.assertEqual(self.judge("We'll repeat these words many times.", -1.42, 3.6), "drop")

    def test_real_speech_kept(self):
        for text, sure in [
            ("Sim.", -0.59),
            ("Ok.", -0.70),
            ("Pode falar.", -0.79),
            ("A gente tá.", -0.79),
            ("Obrigado.", -0.30),
            ("Thank you.", -0.12),
            ("Uma pausa de 1 minuto.", -0.56),
            ("A cidade no Brasil é grande.", -0.3),
            ("Precisamos do projeto e do relatório.", -0.25),
            ("Sim, é isso. É fácil de fazer.", -0.81),
        ]:
            self.assertEqual(self.judge(text, sure), "keep", text)

    def test_credits_and_real_speech(self):
        """整句是片尾话才删，提到字幕和网址的真话要留下，分不清的标成听不清。"""
        for said, verdict in [
            ("Legendas pela comunidade Amara.org", "drop"),
            ("Subtítulos realizados por la comunidad de Amara.org", "drop"),
            ("Thanks for watching!", "drop"),
            ("Obrigado por assistir.", "drop"),
            ("Inscreva-se no canal", "drop"),
            ("字幕由 Amara.org 社区提供", "drop"),
            ("...", "drop"),
            ("Please email the contract to sales@example.com by Friday.", "keep"),
            ("Our site is www.example.com and the price is 500 dollars.", "keep"),
            ("sales@example.com", "keep"),
            ("这个视频的字幕要在周五前交付。", "keep"),
            ("字幕由我们提供。", "keep"),
            ("Los subtítulos cuestan 500 dólares.", "keep"),
            ("As legendas da apresentação custam 500 reais.", "keep"),
            ("Subtitles by Friday.", "keep"),
            ("Thanks for watching the demo, now let's talk price.", "keep"),
            ("Inscreva-se no evento até sexta.", "keep"),
            ("www.example.com", "unclear"),
            ("Subtitles by John Smith", "unclear"),
        ]:
            with self.subTest(said):
                self.assertEqual(self.judge(said, -0.1), verdict)
                # 云端和 Mac 自带识别走这条路，结果要一样
                dropped = []
                words = [dict(text=w, start=3 + i, end=3.5 + i) for i, w in enumerate(said.split())]
                words[-1]["end"] = 20
                out = sentences.words_to_segments(words, dropped=dropped)
                if verdict == "drop":
                    self.assertEqual((out, dropped), ([], [(3, 20)]))
                else:
                    self.assertEqual(
                        [(s["text"], s["start"], bool(s.get("unclear"))) for s in out],
                        [(local.UNCLEAR, 3, True) if verdict == "unclear" else (said, 3, False)],
                    )

    def test_long_speech_is_marked_not_lost(self):
        self.assertEqual(self.judge("Barely audible fragments of a long sentence", -1.78), "unclear")
        segs = [
            ("Bom dia a todos.", -0.2),
            ("garbled words that go on", -2.4),
            ("and on without any sense", -2.4),
            ("E aí", -1.2),
            ("Pode falar.", -0.3),
        ]
        reply = dict(
            segments=[
                dict(
                    text=t,
                    start=i,
                    end=i + 1,
                    avg_logprob=score,
                    compression_ratio=1.0,
                    no_speech_prob=0.0,
                )
                for i, (t, score) in enumerate(segs)
            ]
        )
        dropped = []
        with patch.dict(sys.modules, mlx_whisper=Mock(transcribe=lambda *a, **k: reply)):
            out = local.whisper(np.zeros(16000, "f"), "pt", self.VOCAB, dropped=dropped, model="model")
        self.assertEqual(
            [(p["text"], p["start"], p["end"]) for p in out],
            [("Bom dia a todos.", 0, 1), (local.UNCLEAR, 1, 3), ("Pode falar.", 4, 5)],
        )
        self.assertEqual(dropped, [(3, 4)])

    def hear(self, first, again, prompt=VOCAB, **kw):
        """first 是带提示认出的，again 是不带提示重认的。返回结果和一共认了几次。"""
        calls = []

        def transcribe(audio, initial_prompt=None, **k):
            calls.append(initial_prompt)
            t = again if len(calls) > 1 else first
            return dict(
                segments=[
                    dict(
                        text=t,
                        start=0,
                        end=1,
                        avg_logprob=-0.3,
                        compression_ratio=1.0,
                        no_speech_prob=0.0,
                    )
                ]
                if t
                else []
            )

        with patch.dict(sys.modules, mlx_whisper=Mock(transcribe=transcribe)):
            out = local.whisper(np.zeros(16000, "f"), "pt", prompt, model="model", **kw)
        self.assertTrue(all(c is None for c in calls[1:]))
        return [p["text"] for p in out], len(calls)

    def test_short_line_is_checked_twice(self):
        self.assertEqual(self.hear("Nada.", "E aí"), ([], 2))  # 杂音：换个条件就变了
        self.assertEqual(self.hear("O que é isso?", "Tchau, tchau."), ([], 2))
        self.assertEqual(self.hear("Nada.", ""), ([], 2))
        self.assertEqual(self.hear("Tudo bem.", "Tudo bem."), (["Tudo bem."], 2))
        self.assertEqual(self.hear("Sim, sim.", "Sim. Sim."), (["Sim, sim."], 2))
        self.assertEqual(
            self.hear("Bom, sobre o projeto, como está?", "x"), (["Bom, sobre o projeto, como está?"], 1)
        )  # 长句不重认
        self.assertEqual(self.hear("Nada.", "E aí", fast=True)[1], 1)  # 实时草稿不重认

    def seg(self, text, start, end, speaker="对方", **kw):
        return dict(text=text, start=start, end=end, speaker=speaker, **kw)

    def test_mark_stays_apart_and_untranslated(self):
        def mark(a, b, who="对方"):
            return self.seg(local.UNCLEAR, a, b, who, unclear=True)

        paras = q.paragraphs(
            [self.seg("Oi.", 0, 1), mark(1, 3), mark(6, 8), self.seg("Certo.", 8, 9), mark(9, 10, "我")]
        )
        self.assertEqual(
            [(p["text"], p["start"], p["end"]) for p in paras],
            [("Oi.", 0, 1), (local.UNCLEAR, 1, 8), ("Certo.", 8, 9), (local.UNCLEAR, 9, 10)],
        )
        chat = Mock(return_value='{"t":["嗨","好的"]}')
        with patch.object(cloud, "chat", chat), patch.object(f, "log", Mock()):
            translation.translate_all(dict(config.DEFAULT_CONFIG), paras, Mock())
        chat.assert_called_once()
        self.assertNotIn("听不清", chat.call_args.args[2][1]["content"])
        self.assertEqual([p["zh"] for p in paras], ["嗨", local.UNCLEAR, "好的", local.UNCLEAR])
        self.assertTrue(all(q.warnings(p) == "" for p in paras))

    def test_marks_are_not_echo_of_each_other(self):
        mine = [self.seg(local.UNCLEAR, 0, 5, "我", unclear=True)]
        theirs = [self.seg(local.UNCLEAR, 0, 5, unclear=True)]
        self.assertEqual(q.filter_speakers(mine, theirs, [(0, 5, 0.05, 0.9)]), mine)


if __name__ == "__main__":
    unittest.main(verbosity=2)
