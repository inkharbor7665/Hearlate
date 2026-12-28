"""双声道分段转写，失败时仅补认对应音频。"""

import concurrent.futures
import json
import os
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

from . import audio as pcm
from . import cloud, i18n, local, providers, quality, speech, system, text
from .audio import SR
from .config import UserError, atomic_json, describe
from .config import report as log
from .i18n import t
from .quality import fmt_time

PIECE_LEN = 300.0  # 交给云端时每段最长 5 分钟，只在停顿处切
SHORT_PIECE = 20.0  # 云端不给时间的，切成短段，用段落位置当时间
WHOLE_PIECE = 4 * 3600.0  # 区分发言人时整场一次认完，不然每段的编号对不上
CLOUD_TIMEOUT = 120  # 每段最多等多久（秒）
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
    blank: dict[str, tuple[float, float]] = field(default_factory=dict)  # 有声音没认出字的秒数、总秒数

    def warning(self):
        """一大半都没认出字，多半是语言选错了，要告诉用户。"""
        found = []
        for who, (lost, total) in self.blank.items():
            if lost >= 60 and lost >= 0.4 * total:
                mins = max(1, round(lost / 60))
                who_name = i18n.speaker(who)
                found.append(
                    t("{0}有 1 分钟有声音但没认出字", who_name)
                    if mins == 1
                    else t("{0}有 {1} 分钟有声音但没认出字", who_name, mins)
                )
        return t("{0}，如果说的是别的语言，可以换语言重新识别", i18n.join_list(found)) if found else ""


class Recognized:
    """云端已经认好的段落，存在录音目录里。整理失败后重来时只补没认成的段，不重复上传和计费。"""

    def __init__(self, cfg, path, language):
        self.file = Path(path).with_name("recognized.json")
        endpoint = providers.speech(cfg)
        self.scope = [
            Path(path).stem,
            endpoint.id,
            endpoint.model,
            speech.can_diarize(cfg),
            language,
            *speech.keyterms(cfg),
        ]
        try:
            self.items = json.loads(self.file.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            self.items = {}
        if not isinstance(self.items, dict):
            self.items = {}

    def key(self, piece):
        return json.dumps([*self.scope, *(round(t, 2) for t in piece)], ensure_ascii=False)

    def get(self, piece):
        return self.items.get(self.key(piece))

    def save(self, piece, words):
        self.items[self.key(piece)] = words
        try:
            atomic_json(self.file, self.items)
        except OSError as e:
            log(f"recognized pieces not saved: {describe(e)}")


def unrecognizable(exc, others_ok):
    """云端能连上，就是认不了这一段，重来也一样。标成听不清，不让它挡住整场会议。"""
    if isinstance(exc, cloud.ServiceError):
        return others_ok and exc.status in (400, 413, 422)
    return isinstance(exc, (ValueError, TypeError, KeyError, IndexError))


def cloud_failure(exc, name):
    """没有本机识别顶上时，把失败的原因说清楚。name 是服务商名称。"""
    name = i18n.provider_name(name)
    if isinstance(exc, UserError):
        return UserError(t("{0}，再重新整理", exc))
    status = getattr(exc, "status", None)
    if isinstance(exc, cloud.MissingKeyError):
        reason = t("还没填 {0} 的密钥，请在菜单「设置」里填好", name)
    elif status == 429:
        reason = t("{0} 请求太频繁或额度用完，请稍后再试", name)
    elif isinstance(exc, cloud.PermanentError):
        reason = t("{0} 拒绝了请求（HTTP {1}），请在菜单「设置」里检查密钥和模型", name, status)
    else:
        reason = t("连不上 {0}，请检查网络", name)
    return UserError(t("{0}，再重新整理。已认好的部分不会重复上传", reason))


def transcribe_channel(cfg, path, language, speaker, status, state):
    if not os.path.exists(path) or os.path.getsize(path) <= 44:
        return []
    audio = pcm.read_wav(path)
    if speaker != "对方" and cfg.get("echo_reduction", True):
        ref = os.path.join(os.path.dirname(path), "system.wav")
        if os.path.isfile(ref) and os.path.getsize(ref) > 44:
            status.set("running", t("检查双声道回声"))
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
    out = recognize(cfg, path, audio, regions, language, speaker, status, state)
    lost = sum(b - a for a, b in regions if not any(s["start"] < b and s["end"] > a for s in out))
    state.blank[speaker] = (lost, total)
    if lost >= 5:
        log(f"{speaker}: {lost:.0f}s of {total:.0f}s has sound but no text")
    return out


def recognize(cfg, path, audio, regions, language, speaker, status, state):
    """认一路声音里说话的部分。云端没认成的，由本机补。"""
    label = i18n.speaker(speaker)
    endpoint = providers.speech(cfg)
    only_local = endpoint.api == "local"
    if only_local and not local.installed():
        raise UserError(t("还没安装本机识别，请在菜单「设置」里安装，再重新整理"))
    use_local = "whisper" if local.installed() else None
    if use_local is None and endpoint.api != "system" and system.ready(language):
        use_local = "system"  # 没装 Whisper 时，用 Mac 自带的顶上
    if only_local:
        state.engines.add(use_local)
        return local_regions(use_local, audio, regions, language, cfg, speaker, status, label)

    diarize = speaker != "我" and speech.can_diarize(cfg)
    if diarize:
        pieces = split_pieces(audio, regions, WHOLE_PIECE)
    elif speech.has_timing(cfg):
        pieces = split_pieces(audio, regions)
    else:
        pieces = pcm.group_chunks(regions, audio, max_len=SHORT_PIECE, max_gap=1.0)
    # 整场一次上传时，按长度放宽等待时间
    limit = max(CLOUD_TIMEOUT, int(max(b - a for a, b in pieces) / 5))
    log(f"{speaker}: {len(pieces)} pieces for {endpoint.id}")
    recognized = Recognized(cfg, path, language)
    results = {i: words for i, p in enumerate(pieces) if (words := recognized.get(p)) is not None}
    todo = [i for i in range(len(pieces)) if i not in results]
    if results:
        log(f"{speaker}: {len(results)} pieces already recognized")
    elif state.offline and use_local:  # 有认好的就留着，只补缺的
        state.engines.add(use_local)
        return local_regions(use_local, audio, regions, language, cfg, speaker, status, label)
    failed, errors = [], {}

    guard = threading.Lock()
    channel_cfg = {**cfg, "diarize": diarize}  # 「我」只有一个人，不用区分

    def piece_failed(i, exc):
        """一段彻底没认成。连着 GIVE_UP_AFTER 段都这样，才认定云端用不了，剩下的不再等云端。"""
        with guard:
            errors[i] = exc
            state.failures += 1
            if state.failures >= GIVE_UP_AFTER:
                state.offline = True

    def work(i, timeout=limit, tries=2):
        """认一段，返回带时间的词。云端说没有字就返回空列表，这一段留空；没认成返回 None，改由本机补。"""
        a, b = pieces[i]
        for n in range(1, tries + 1):
            if state.offline:
                return None
            t = time.time()
            try:
                words = speech.transcribe(
                    channel_cfg, audio[int(a * SR) : int(b * SR)], language, timeout=timeout
                )
            except Exception as e:
                log(
                    f"{endpoint.id} stt error {speaker} piece {i} try {n}: {describe(e)} after {time.time() - t:.0f}s"
                )
                if n < tries and not isinstance(e, cloud.PermanentError):
                    time.sleep(RETRY_WAIT)
                    continue
                piece_failed(i, e)
                return None
            with guard:
                state.failures = 0
                recognized.save(pieces[i], words)
            log(
                f"{endpoint.id} stt {speaker} piece {i}: {b - a:.0f}s audio, {len(words)} words, took {time.time() - t:.1f}s"
            )
            if not words:  # 不让本机 whisper 补：它遇到杂音会编话
                log(
                    f"{endpoint.id} stt {speaker} piece {i}: no speech, left blank {fmt_time(a)}-{fmt_time(b)}"
                )
            return words

    status.set("running", t("认{0}说的话 {1}%", label, 0))
    if state.probe and todo:
        # 会议结束时云端就连不上：先拿一段试，不行就不再试别的段，免得每段都等到超时
        state.probe = False
        i = todo[0]
        words = work(i, timeout=max(PROBE_TIMEOUT, limit if diarize else 0), tries=1)
        if words is not None:
            results[todo.pop(0)] = words
        elif use_local:
            state.offline = True
            log("probe failed, using local recognition")
            if not results:
                state.engines.add(use_local)
                return local_regions(
                    use_local, audio, regions, language, cfg, speaker, status, t("{0}（本机）", label)
                )
        elif unrecognizable(errors[i], bool(results)):
            failed.append(todo.pop(0))
        else:
            raise cloud_failure(errors[i], endpoint.name)
    done = len(pieces) - len(todo)
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        futs = {pool.submit(work, i): i for i in todo}
        for fut in concurrent.futures.as_completed(futs):
            i = futs[fut]
            words = fut.result()
            if words is None:
                failed.append(i)
            else:
                results[i] = words
            done += 1
            status.set("running", t("认{0}说的话 {1}%", label, int(done / len(pieces) * 100)))
    if failed and not use_local:
        for i in failed:
            if not unrecognizable(errors.get(i), bool(results)):
                raise cloud_failure(errors.get(i) or next(iter(errors.values())), endpoint.name)
        state.offline, state.failures = False, 0  # 云端是通的，另一路照常认
        log(f"{speaker}: {len(failed)} pieces marked unclear")
    elif state.offline:
        log("cloud unavailable, using local recognition for the rest")

    out = []
    for i, (a, b) in enumerate(pieces):
        if i not in results:
            continue
        words = [{**w, "start": a + w["start"], "end": min(b, a + w["end"])} for w in results[i]]
        dropped = []
        for s in text.words_to_segments(words, dropped=dropped):
            out.append({**s, "speaker": speaker})
        for x, y in dropped:
            log(f"stt {speaker}: probably noise, left blank {fmt_time(x)}-{fmt_time(y)}")
    number_speakers(out)
    if results:
        state.engines.add("cloud")
    if failed and not use_local:
        out += [
            {
                "start": pieces[i][0],
                "end": pieces[i][1],
                "speaker": speaker,
                "text": local.UNCLEAR,
                "unclear": True,
            }
            for i in failed
        ]
    elif failed:
        # 云端没认成的几段（多半是断网），用本机识别补上
        state.engines.add(use_local)
        sub = [
            (max(ra, pieces[i][0]), min(rb, pieces[i][1]))
            for i in sorted(failed)
            for ra, rb in regions
            if rb > pieces[i][0] and ra < pieces[i][1]
        ]
        out += local_regions(
            use_local, audio, sub, language, cfg, speaker, status, t("{0}（本机补认）", label)
        )
    return sorted(out, key=lambda s: s["start"])


def number_speakers(segments):
    """按先后顺序把发言人编成「对方 1」「对方 2」。只有一个人时不编号。"""
    order = list(dict.fromkeys(s["who"] for s in segments if "who" in s))
    for s in segments:
        who = s.pop("who", None)
        if who is not None and len(order) > 1:
            s["speaker"] = f"{s['speaker']} {order.index(who) + 1}"


def split_pieces(audio, regions, longest=PIECE_LEN):
    """把说话段落拼成不超过 longest 秒的大段，只在停顿处断开；前后各留 0.3 秒。"""
    total = len(audio) / SR
    regs = []
    for s, e in regions:  # 一口气说得太长（几乎不会有），就在最安静的地方切
        while e - s > longest:
            cut = pcm.quietest_point(audio, s + longest * 0.8, s + longest)
            regs.append((s, cut))
            s = cut
        regs.append((s, e))
    pieces = []
    for s, e in regs:
        if pieces and e - pieces[-1][0] <= longest:
            pieces[-1][1] = e
        else:
            pieces.append([s, e])
    return [(max(0.0, a - 0.3), min(total, b + 0.3)) for a, b in pieces]


def local_regions(engine, audio, regions, language, cfg, speaker, status, label):
    """在本机识别。engine 是 whisper 或 system。"""
    model = local.model_path(cfg) if engine == "whisper" else None
    vocab = cfg["vocabulary"]
    chunks = pcm.group_chunks(regions, audio)
    total = sum(b - a for a, b in chunks)
    out, done = [], 0.0
    prev = ""
    for i, (a, b) in enumerate(chunks):
        status.set("running", t("认{0}说的话 {1}%", label, int(done / max(total, 1) * 100)))
        seg = audio[int(a * SR) : int(b * SR)]
        prompt = local.prompt(vocab, prev)
        dropped = []
        try:
            if engine == "system":
                parts = text.words_to_segments(system.transcribe(seg, language, vocab), dropped=dropped)
            else:
                parts = local.whisper(seg, language, prompt, dropped=dropped, model=model)
        except Exception as e:
            log(f"{engine} error {speaker} chunk {i}: {describe(e)}")
            raise RuntimeError(
                t("{0}第 {1} 段本机识别失败，录音已保留", i18n.speaker(speaker), i + 1)
            ) from e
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
