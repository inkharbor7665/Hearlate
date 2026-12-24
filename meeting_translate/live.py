"""从标准输入读取 16 kHz float32 单声道，逐行输出 JSON 字幕事件。"""

import collections
import json
import os
import sys
import threading
import time

import numpy as np

from . import audio as pcm
from . import config, local
from .audio import FRAME, SR


def emit(obj):
    sys.stdout.write(json.dumps(obj, ensure_ascii=False) + "\n")
    sys.stdout.flush()


END_SILENCE = 0.7  # 停顿这么久算一句说完
MIN_SPEECH = 0.35  # 比这短的不认
MAX_UTT = 14.0  # 一句最长这么久，超了就在安静处切
SPLIT_AFTER = 5.0  # 说了这么久还没停，就把 whisper 已分好的整句先定下来
PRE_PAD = 0.3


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


def main(language=None):
    cfg = config.load_config()
    language = language or cfg["language"]
    vocab = os.getenv("MEETING_VOCAB", cfg["vocabulary"])
    model = local.model_path(cfg)
    log(f"start lang={language}")
    t = time.time()
    local.whisper(np.zeros(SR, dtype=np.float32), language, fast=True, model=model)  # 先把模型载进来
    log(f"model ready {time.time() - t:.1f}s")
    emit({"t": "ready"})

    feed = Feed()
    audio = np.zeros(0, dtype=np.float32)
    base = 0  # audio[0] 对应的绝对采样点
    vad_pos = 0  # 已经判断过说没说话的绝对采样点
    history = collections.deque(maxlen=int(10 / 0.03))
    recent = collections.deque(maxlen=5)
    utt_start = None
    last_speech = 0
    uid = 1
    last_partial_at = 0  # 上次出草稿时的音频长度（绝对采样点）
    prev_text = ""

    def clip(a, b):
        return audio[max(0, a - base) : max(0, b - base)]

    def prompt():
        tail = prev_text[-150:]
        return (vocab + ". " + tail).strip()

    def recognize(seg, **kw):
        # 没认清的多半是乱编的，实时字幕里不显示；会后整理会在记录里标出来
        return [
            p for p in local.whisper(seg, language, prompt(), model=model, **kw) if not p.get("unclear")
        ]

    def finalize(a, b):
        nonlocal uid, prev_text
        seg = clip(a, b)
        text = ""
        if len(seg) >= MIN_SPEECH * SR:
            try:
                parts = recognize(seg)
                text = " ".join(p["text"] for p in parts).strip()
            except Exception as e:
                log(f"final error {config.describe(e)}")
        if text:
            emit(
                {
                    "t": "final",
                    "uid": uid,
                    "text": text,
                    "start": round(a / SR, 2),
                    "end": round(b / SR, 2),
                }
            )
            prev_text = text
        else:
            emit({"t": "drop", "uid": uid})
        uid += 1

    while True:
        chunks, closed = feed.take()
        if chunks:
            audio = np.concatenate([audio] + chunks)
        now = base + len(audio)

        # 逐帧判断有没有人在说话
        while vad_pos + FRAME <= now:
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

        if closed and not chunks:
            if utt_start is not None and last_speech - utt_start >= MIN_SPEECH * SR:
                finalize(utt_start, min(now, last_speech + int(0.25 * SR)))
            log("stdin closed, exit")
            return

        did = False
        if utt_start is not None:
            silence = (now - last_speech) / SR
            length = (now - utt_start) / SR
            if silence >= END_SILENCE:
                if (last_speech - utt_start) / SR >= MIN_SPEECH:
                    finalize(utt_start, min(now, last_speech + int(0.25 * SR)))
                else:
                    emit({"t": "drop", "uid": uid})
                    uid += 1
                utt_start = None
                did = True
            elif length >= MAX_UTT:
                cut_sec = pcm.quietest_point(clip(utt_start, now), 7.0, length - 0.3)
                cut = utt_start + int(cut_sec * SR)
                finalize(utt_start, cut)
                utt_start = cut
                last_partial_at = cut
                did = True
            elif length >= 0.8 and now - last_partial_at >= 0.4 * SR:
                last_partial_at = now
                try:
                    parts = recognize(clip(utt_start, now), fast=True)
                    # 一口气说个不停时，whisper 已经分出了完整的句子，就把前面几句先定下来，
                    # 不用等停顿，也不用在半句话中间硬切。
                    if length >= SPLIT_AFTER and len(parts) >= 2 and parts[-1]["start"] >= 2.0:
                        split = utt_start + int(parts[-1]["start"] * SR)
                        text = " ".join(p["text"] for p in parts[:-1]).strip()
                        emit(
                            {
                                "t": "final",
                                "uid": uid,
                                "text": text,
                                "start": round(utt_start / SR, 2),
                                "end": round(split / SR, 2),
                            }
                        )
                        prev_text = text
                        uid += 1
                        utt_start = split
                        parts = parts[-1:]
                    text = " ".join(p["text"] for p in parts).strip()
                    if text:
                        emit({"t": "partial", "uid": uid, "text": text})
                except Exception as e:
                    log(f"partial error {config.describe(e)}")
                did = True

        # 只留最近一段音频，长会议不占内存
        keep_from = min(utt_start if utt_start is not None else now, now - 30 * SR, vad_pos)
        if keep_from - base > 60 * SR:
            drop = keep_from - base
            audio = audio[drop:]
            base += drop

        if not did:
            time.sleep(0.05)
