"""双声道分段转写，失败时仅补认对应音频。"""

import concurrent.futures
import os
import threading
import time
from dataclasses import dataclass, field

import numpy as np

from . import audio as pcm
from . import cloud, local, quality
from .audio import SR
from .config import describe
from .config import report as log
from .quality import fmt_time

PIECE_LEN = 300.0  # 交给 xAI 时每段最长 5 分钟，只在停顿处切
XAI_TIMEOUT = 120  # 每段最多等多久（秒）
PROBE_TIMEOUT = 30  # 会议结束时云端就连不上，先拿一段试的上限
RETRY_WAIT = 3  # 一段失败后隔几秒重试（只重试一次）
GIVE_UP_AFTER = 2  # 连着几段都失败（每段都重试过），才整场改用本机


@dataclass
class RecognitionState:
    """两条音轨共享本次任务的失败计数，不向用户配置写入运行状态。"""

    probe: bool = False
    offline: bool = False
    failures: int = 0
    echo: list = field(default_factory=list)
    engines: set[str] = field(default_factory=set)


def transcribe_channel(cfg, path, language, speaker, status, state):
    label = speaker
    if not os.path.exists(path) or os.path.getsize(path) <= 44:
        return []
    audio = pcm.read_wav(path)
    if speaker == "我" and cfg.get("echo_reduction", True):
        ref = os.path.join(os.path.dirname(path), "system.wav")
        if os.path.isfile(ref) and os.path.getsize(ref) > 44:
            status.set("running", "检查双声道回声")
            x = np.memmap(ref, mode="r", dtype="<i2", offset=44, shape=(pcm.wav_samples(ref),))
            # 分块读参考声道，限制长会议的内存占用
            evidence = []
            block = 60 * SR
            for pos in range(0, min(len(x), len(audio)), block):
                start = max(0, pos - SR)
                end = pos + block
                clean, stats = quality.reduce_echo(
                    audio[start:end], x[start:end].astype("float32") / 32768
                )
                audio[pos:end] = clean[pos - start :]
                evidence.extend(
                    (a + start / SR, b + start / SR, delay, peak)
                    for a, b, delay, peak in stats
                    if a >= (pos - start) / SR
                )
            state.echo = evidence
            log(f"echo reduction: {len(evidence)} windows")
    regions = pcm.speech_regions(audio)
    total = sum(b - a for a, b in regions)
    log(f"{speaker}: {len(audio) / SR:.0f}s audio, {len(regions)} regions, {total:.0f}s speech")
    if not regions:
        return []
    if cfg.get("final_asr", "xai") != "xai" or state.offline:
        state.engines.add("whisper")
        return whisper_regions(audio, regions, language, cfg, speaker, status, label)

    pieces = split_pieces(audio, regions)
    log(f"{speaker}: {len(pieces)} pieces for xAI")
    results, failed = {}, []
    done = 0

    guard = threading.Lock()

    def piece_failed():
        """一段彻底没认成。连着 GIVE_UP_AFTER 段都这样，才认定云端用不了，剩下的整场改用本机。"""
        with guard:
            state.failures += 1
            if state.failures >= GIVE_UP_AFTER:
                state.offline = True

    def work(i, timeout=XAI_TIMEOUT, tries=2):
        """认一段，返回带时间的词。云端说没有字就返回空列表，这一段留空；没认成返回 None，改由本机补。"""
        a, b = pieces[i]
        for n in range(1, tries + 1):
            if state.offline:
                return None
            t = time.time()
            try:
                words = cloud.xai_stt(
                    cfg, audio[int(a * SR) : int(b * SR)], language, timeout=timeout, retries=1
                )
            except Exception as e:
                log(
                    f"xai stt error {speaker} piece {i} try {n}: {describe(e)} after {time.time() - t:.0f}s"
                )
                if n < tries and not isinstance(e, cloud.PermanentError):
                    time.sleep(RETRY_WAIT)
                    continue
                piece_failed()
                return None
            with guard:
                state.failures = 0
            log(
                f"xai stt {speaker} piece {i}: {b - a:.0f}s audio, {len(words)} words, took {time.time() - t:.1f}s"
            )
            if not words:  # 不让本机 whisper 补：它遇到杂音会编话
                log(f"xai stt {speaker} piece {i}: no speech, left blank {fmt_time(a)}-{fmt_time(b)}")
            return words

    status.set("running", f"认{label}说的话 0%")
    first = 0
    if state.probe:
        # 会议结束时云端就连不上：先拿一段试，不行就整场用本机，免得每段都等到超时
        state.probe = False
        words = work(0, timeout=PROBE_TIMEOUT, tries=1)
        if words is None:
            state.offline = True
            log("probe failed, using local recognition")
            state.engines.add("whisper")
            return whisper_regions(audio, regions, language, cfg, speaker, status, label + "（本机）")
        results[0] = words
        first = done = 1
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        futs = {pool.submit(work, i): i for i in range(first, len(pieces))}
        for fut in concurrent.futures.as_completed(futs):
            i = futs[fut]
            words = fut.result()
            if words is None:
                failed.append(i)
            else:
                results[i] = words
            done += 1
            status.set("running", f"认{label}说的话 {int(done / len(pieces) * 100)}%")
    if state.offline:
        log("cloud unavailable, using local recognition for the rest")

    out = []
    for i, (a, b) in enumerate(pieces):
        if i not in results:
            continue
        words = [
            {"text": w["text"], "start": a + w["start"], "end": min(b, a + w["end"])} for w in results[i]
        ]
        for s in cloud.words_to_segments(words):
            out.append({**s, "speaker": speaker})
    if results:
        state.engines.add("xai")
    if failed:
        # xAI 没认成的几段（多半是断网），用本机 whisper 补上
        state.engines.add("whisper")
        sub = [
            (max(ra, pieces[i][0]), min(rb, pieces[i][1]))
            for i in sorted(failed)
            for ra, rb in regions
            if rb > pieces[i][0] and ra < pieces[i][1]
        ]
        out += whisper_regions(audio, sub, language, cfg, speaker, status, label + "（本机补认）")
    return sorted(out, key=lambda s: s["start"])


def split_pieces(audio, regions):
    """把说话段落拼成不超过 5 分钟的大段，只在停顿处断开；前后各留 0.3 秒。"""
    total = len(audio) / SR
    regs = []
    for s, e in regions:  # 一口气说超过 5 分钟（几乎不会有），就在最安静的地方切
        while e - s > PIECE_LEN:
            cut = pcm.quietest_point(audio, s + PIECE_LEN * 0.8, s + PIECE_LEN)
            regs.append((s, cut))
            s = cut
        regs.append((s, e))
    pieces = []
    for s, e in regs:
        if pieces and e - pieces[-1][0] <= PIECE_LEN:
            pieces[-1][1] = e
        else:
            pieces.append([s, e])
    return [(max(0.0, a - 0.3), min(total, b + 0.3)) for a, b in pieces]


def whisper_regions(audio, regions, language, cfg, speaker, status, label):
    model = local.model_path(cfg)
    vocab = cfg["vocabulary"]
    chunks = pcm.group_chunks(regions, audio)
    total = sum(b - a for a, b in chunks)
    out, done = [], 0.0
    prev = ""
    for i, (a, b) in enumerate(chunks):
        status.set("running", f"认{label}说的话 {int(done / max(total, 1) * 100)}%")
        seg = audio[int(a * SR) : int(b * SR)]
        prompt = (vocab + ". " + prev[-150:]).strip()
        dropped = []
        try:
            parts = local.whisper(seg, language, prompt, dropped=dropped, model=model)
        except Exception as e:
            log(f"whisper error {speaker} chunk {i}: {describe(e)}")
            raise RuntimeError(f"{speaker}第 {i + 1} 段本机识别失败，录音已保留") from e
        for p in parts:
            s, e = a + p["start"], min(b, a + p["end"])
            item = {"start": s, "end": max(e, s + 0.1), "speaker": speaker, "text": p["text"]}
            if p.get("unclear"):
                item["unclear"] = True
                log(f"whisper {speaker}: unclear {fmt_time(s)}-{fmt_time(e)}")
            else:
                prev = p["text"]
            out.append(item)
        for x, y in dropped:
            log(
                f"whisper {speaker}: probably noise, left blank {fmt_time(a + x)}-{fmt_time(min(b, a + max(x, y)))}"
            )
        done += b - a
    return out
