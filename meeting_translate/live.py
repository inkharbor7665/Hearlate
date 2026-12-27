"""从标准输入读取 16 kHz float32 单声道，逐行输出 JSON 字幕事件。

默认用本机 Whisper。加 --cloud 时，把断好的每一句上传给 live_asr 指定的云端服务，
给没有流式接口的服务商用。上传按次计费，所以这时不出草稿，每句说完才有字。
"""

import collections
import json
import os
import sys
import threading
import time

import numpy as np

from . import audio as pcm
from . import cloud, config, local, providers, speech, text
from .audio import FRAME, SR
from .i18n import t


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


END_SILENCE = 0.7  # 停顿这么久算一句说完
EARLY = 0.25  # 刚停这么久就先认整句。等到确定说完时多半已经认好了，字幕能早出来一两秒
MIN_SPEECH = 0.35  # 比这短的不认
MAX_UTT = 14.0  # 一句最长这么久，超了就在安静处切
SPLIT_AFTER = 5.0  # 说了这么久还没停，就把 whisper 已分好的整句先定下来
PRE_PAD = 0.3
CLOUD_MAX_UTT = 8.0  # 按句上传时没有草稿，一句切短一点，字幕才不会等太久
CLOUD_TIMEOUT = 12
STEP = int(0.4 * SR)  # 每次最多往前走这么多。补听时会一下送来几十秒，一次吞下就断不开句子


def log(msg):
    config.log("worker", msg)


class Feed:
    """后台线程不停地读标准输入，主线程认字时也不会把管道堵住。"""

    def __init__(self):
        self.lock = threading.Lock()
        self.pending = []
        self.closed = False
        threading.Thread(target=self.run, daemon=True).start()

    def run(self):
        rest = b""
        stdin = sys.stdin.buffer
        while True:
            data = stdin.read1(65536)
            if not data:
                break
            data = rest + data
            n = len(data) // 4 * 4
            rest = data[n:]
            if n:
                arr = np.frombuffer(data[:n], dtype="<f4").copy()
                with self.lock:
                    self.pending.append(arr)
        with self.lock:
            self.closed = True

    def take(self):
        with self.lock:
            p, self.pending = self.pending, []
            return p, self.closed


def cloud_recognizer(cfg, language):
    """按句上传。失败就退出，由应用换成本机识别或重连，并把没认的声音重新送一遍，不会漏句。"""
    endpoint = providers.speech(cfg, "live")
    if endpoint.api == "local":
        raise SystemExit(t("live_asr 是本机识别，不能加 --cloud"))

    def recognize(seg):
        try:
            return speech.transcribe(cfg, seg, language, timeout=CLOUD_TIMEOUT, retries=2, stage="live")
        except Exception as e:
            log(f"cloud {endpoint.id} failed: {config.describe(e)}")
            status = getattr(e, "status", None) or (401 if isinstance(e, cloud.MissingKeyError) else 0)
            if 400 <= status < 500 and status not in (408, 429):
                emit({"t": "refused", "status": status})
            raise SystemExit(1) from e

    return recognize


def main(language=None, use_cloud=False):
    cfg = config.load_config()
    language = language or cfg["language"]
    vocab = os.getenv("MEETING_VOCAB", cfg["vocabulary"])
    log(f"start lang={language} cloud={use_cloud}")
    if use_cloud:
        upload = cloud_recognizer({**cfg, "vocabulary": vocab}, language)
    else:
        t = time.time()
        model = local.model_path(cfg)
        local.whisper(np.zeros(SR, dtype=np.float32), language, fast=True, model=model)  # 先把模型载进来
        log(f"model ready {time.time() - t:.1f}s")
    max_utt = CLOUD_MAX_UTT if use_cloud else MAX_UTT
    emit({"t": "ready"})

    feed = Feed()
    audio = np.zeros(0, dtype=np.float32)
    waiting = np.zeros(0, dtype=np.float32)  # 收到了还没处理的声音
    base = 0  # audio[0] 对应的绝对采样点
    vad_pos = 0  # 已经判断过说没说话的绝对采样点
    history = collections.deque(maxlen=int(10 / 0.03))
    recent = collections.deque(maxlen=5)
    utt_start = None
    last_speech = 0
    uid = 1
    last_partial_at = 0  # 上次出草稿时的音频长度（绝对采样点）
    prev_text = ""
    early = None  # 提前认好的（起点，终点，结果）

    def clip(a, b):
        return audio[max(0, a - base) : max(0, b - base)]

    def recognize(seg, **kw):
        if use_cloud:
            return upload(seg)
        # 没认清的多半是乱编的，实时字幕里不显示；会后整理会在记录里标出来
        return [
            p
            for p in local.whisper(seg, language, local.prompt(vocab, prev_text), model=model, **kw)
            if not p.get("unclear")
        ]

    def finalize(a, b):
        nonlocal uid, prev_text
        seg = clip(a, b)
        said = ""
        if len(seg) >= MIN_SPEECH * SR:
            try:
                ready = early is not None and early[:2] == (a, b)
                said = text.join_words(early[2] if ready else recognize(seg)).strip()
            except Exception as e:
                log(f"final error {config.describe(e)}")
        if said:
            emit(
                {
                    "t": "final",
                    "uid": uid,
                    "text": said,
                    "start": round(a / SR, 2),
                    "end": round(b / SR, 2),
                }
            )
            prev_text = said
        else:
            emit({"t": "drop", "uid": uid})
        uid += 1

    while True:
        chunks, closed = feed.take()
        if chunks:
            waiting = np.concatenate([waiting, *chunks])
        moved = len(waiting) > 0
        audio, waiting = np.concatenate([audio, waiting[:STEP]]), waiting[STEP:]
        behind = len(waiting) > 0  # 还有没处理的声音，先赶上，不出草稿
        now = base + len(audio)

        # 逐帧判断有没有人在说话。一停够就先收这一句，不能等看完整段，后面可能又开口了
        paused = False
        while vad_pos + FRAME <= now and not paused:
            fr = audio[vad_pos - base : vad_pos - base + FRAME]
            db = float(20 * np.log10(np.sqrt(np.mean(fr * fr) + 1e-12) + 1e-10))
            thr = (
                pcm.speech_threshold(np.fromiter(history, dtype=np.float32))
                if len(history) > 30
                else -45.0
            )
            history.append(db)
            recent.append(db > thr)
            if sum(recent) >= 3:
                if utt_start is None:
                    utt_start = max(base, vad_pos - int(PRE_PAD * SR) - 4 * FRAME)
                    last_partial_at = utt_start
                last_speech = vad_pos + FRAME
            vad_pos += FRAME
            paused = utt_start is not None and vad_pos - last_speech >= END_SILENCE * SR

        if closed and not moved and not paused:
            if utt_start is not None and last_speech - utt_start >= MIN_SPEECH * SR:
                finalize(utt_start, min(now, last_speech + int(EARLY * SR)))
            log("stdin closed, exit")
            return

        did = False
        if utt_start is not None:
            length = (now - utt_start) / SR
            if paused:
                if (last_speech - utt_start) / SR >= MIN_SPEECH:
                    finalize(utt_start, min(now, last_speech + int(EARLY * SR)))
                else:
                    emit({"t": "drop", "uid": uid})
                    uid += 1
                utt_start = None
                did = True
            elif length >= max_utt:
                cut_sec = pcm.quietest_point(clip(utt_start, now), max_utt / 2, length - 0.3)
                cut = utt_start + int(cut_sec * SR)
                finalize(utt_start, cut)
                utt_start = cut
                last_partial_at = cut
                did = True
            elif (
                not use_cloud
                and not behind
                and now - last_speech >= EARLY * SR
                and last_speech - utt_start >= MIN_SPEECH * SR
            ):
                # 停下来以后声音没有变，只认一次
                end = last_speech + int(EARLY * SR)
                if early is None or early[:2] != (utt_start, end):
                    try:
                        early = (utt_start, end, recognize(clip(utt_start, end)))
                        if draft := text.join_words(early[2]).strip():
                            emit({"t": "partial", "uid": uid, "text": draft})
                    except Exception as e:
                        log(f"early error {config.describe(e)}")
                        early = None
                    last_partial_at = now
                    did = True
            elif not use_cloud and not behind and length >= 0.8 and now - last_partial_at >= 0.4 * SR:
                last_partial_at = now
                try:
                    parts = recognize(clip(utt_start, now), fast=True)
                    # 一口气说个不停时，whisper 已经分出了完整的句子，就把前面几句先定下来，
                    # 不用等停顿，也不用在半句话中间硬切。
                    if length >= SPLIT_AFTER and len(parts) >= 2 and parts[-1]["start"] >= 2.0:
                        split = utt_start + int(parts[-1]["start"] * SR)
                        said = text.join_words(parts[:-1]).strip()
                        emit(
                            {
                                "t": "final",
                                "uid": uid,
                                "text": said,
                                "start": round(utt_start / SR, 2),
                                "end": round(split / SR, 2),
                            }
                        )
                        prev_text = said
                        uid += 1
                        utt_start = split
                        parts = parts[-1:]
                    draft = text.join_words(parts).strip()
                    if draft:
                        emit({"t": "partial", "uid": uid, "text": draft})
                except Exception as e:
                    log(f"partial error {config.describe(e)}")
                did = True

        # 只留最近一段音频，长会议不占内存
        keep_from = min(utt_start if utt_start is not None else now, now - 30 * SR, vad_pos)
        if keep_from - base > 60 * SR:
            drop = keep_from - base
            audio = audio[drop:]
            base += drop

        if not did and not len(waiting):
            time.sleep(0.05)
