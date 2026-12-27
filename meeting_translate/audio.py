"""16 kHz PCM 读写和按音量断句。"""

import os
import struct

import numpy as np

from .config import UserValueError
from .i18n import t

SR = 16000
FRAME = 480  # 30 ms
# macOS 自带的音频工具，不需要用户另装 FFmpeg
AFCONVERT = "/usr/bin/afconvert"
AFINFO = "/usr/bin/afinfo"


def wav_samples(path):
    """只接受 AlignedWriter 的固定 PCM 格式，崩溃时按实际文件长度恢复。"""
    with open(path, "rb") as f:
        header = f.read(44)
        if (
            len(header) != 44
            or header[:4] != b"RIFF"
            or header[8:16] != b"WAVEfmt "
            or header[16:36] != struct.pack("<IHHIIHH", 16, 1, 1, SR, SR * 2, 2, 16)
            or header[36:40] != b"data"
        ):
            raise UserValueError(t("录音格式不匹配，已保留原文件"))
        return (os.fstat(f.fileno()).st_size - 44) // 2


def read_wav(path):
    n = wav_samples(path)
    audio = np.fromfile(path, dtype="<i2", count=n, offset=44).astype(np.float32)
    audio /= 32768.0  # 原地算，长会议少占一半内存
    return audio


def frame_db(audio):
    """每 30 毫秒一帧的音量（dBFS）。"""
    n = len(audio) // FRAME
    if n == 0:
        return np.zeros(0, dtype=np.float32)
    x = audio[: n * FRAME].reshape(n, FRAME)
    out = np.empty(n, dtype=np.float32)
    step = 20000  # 分段算，两小时的录音不用再占一份同样大的内存
    for i in range(0, n, step):
        part = x[i : i + step]
        rms = np.sqrt(np.mean(part * part, axis=1) + 1e-12)
        out[i : i + step] = 20 * np.log10(rms + 1e-10)
    return out


def speech_threshold(db_history):
    """按最近的底噪定一个「算在说话」的音量线。"""
    if len(db_history) == 0:
        return -48.0
    noise = float(np.percentile(db_history, 15))
    return float(min(max(-48.0, noise + 12.0), -32.0))


def speech_regions(audio, min_silence=0.6, pad=0.2):
    """整段录音里找出有人说话的段落，返回 [(开始秒, 结束秒)]。"""
    db = frame_db(audio)
    if len(db) == 0:
        return []
    # 底噪按 10 秒一段分别估，兼顾会议中途环境变化
    win = int(10 / 0.03)
    flags = np.zeros(len(db), dtype=bool)
    for i in range(0, len(db), win):
        seg = db[max(0, i - win) : i + 2 * win]
        thr = speech_threshold(seg)
        flags[i : i + win] = db[i : i + win] > thr
    # 平滑：5 帧里有 3 帧够响才算
    k = np.convolve(flags.astype(np.int32), np.ones(5, dtype=np.int32), mode="same") >= 3
    regions, start, quiet = [], None, 0
    max_quiet = int(min_silence / 0.03)
    for i, s in enumerate(k):
        if s:
            if start is None:
                start = i
            quiet = 0
        elif start is not None:
            quiet += 1
            if quiet > max_quiet:
                regions.append((start, i - quiet + 1))
                start, quiet = None, 0
    if start is not None:
        regions.append((start, len(k)))
    total = len(audio) / SR
    out = []
    for a, b in regions:
        if (b - a) * 0.03 < 0.25:  # 太短的咔哒声不要
            continue
        s, e = max(0.0, a * 0.03 - pad), min(total, b * 0.03 + pad)
        if out and s - out[-1][1] < 0.3:
            out[-1] = (out[-1][0], e)
        else:
            out.append((s, e))
    return out


def group_chunks(regions, audio, max_len=28.0, max_gap=2.0):
    """把说话段落拼成不超过 28 秒的块，交给 whisper。"""
    chunks = []
    for s, e in regions:
        # 一段话本身太长，就在最安静的地方切开
        while e - s > max_len:
            cut = quietest_point(audio, s + max_len * 0.6, s + max_len)
            chunks.append([s, cut])
            s = cut
        if chunks and s - chunks[-1][1] <= max_gap and e - chunks[-1][0] <= max_len:
            chunks[-1][1] = e
        else:
            chunks.append([s, e])
    return [(a, b) for a, b in chunks]


def quietest_point(audio, a, b):
    sa, sb = int(a * SR), int(b * SR)
    db = frame_db(audio[sa:sb])
    if len(db) == 0:
        return b
    # 用 0.3 秒滑动平均找最安静的点
    sm = np.convolve(db, np.ones(10) / 10, mode="same")
    return a + int(np.argmin(sm)) * 0.03
