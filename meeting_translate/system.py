"""Mac 自带的语音识别（macOS 26 起），声音不离开这台电脑，不用密钥，也不用另外下载大模型。

真正干活的是 system-speech 小程序，打包时放在应用的 Contents/MacOS 里。
"""

import contextlib
import json
import os
import platform
import subprocess
import tempfile
import wave
from pathlib import Path

import numpy as np

from . import audio as pcm
from . import cloud, i18n, providers
from .audio import SR
from .config import UserError, describe, log
from .i18n import t


class NotReady(UserError, cloud.PermanentError):
    """缺语音包或不支持这种语言。重试没有用，要用户去处理。"""


def tool():
    """找不到小程序，或者系统太旧时返回 None。开发时用环境变量指定。"""
    path = (
        os.getenv("MEETING_SPEECH_TOOL") or Path(__file__).resolve().parents[3] / "MacOS/HearlateSpeech"
    )
    if not os.access(path, os.X_OK) or not Path(path).is_file():
        return None
    major = platform.mac_ver()[0].split(".")[0]
    return str(path) if major.isdigit() and int(major) >= 26 else None


def _name(language):
    return i18n.language_name(language) if language in providers.LANGUAGE_NAMES else ""


def _run(*args, vocabulary="", timeout=60):
    if (path := tool()) is None:
        raise NotReady(t("Mac 自带识别要 macOS 26 或更新的系统"))
    env = {**os.environ, "MEETING_VOCAB": vocabulary}
    done = subprocess.run([path, *args], capture_output=True, env=env, timeout=timeout, check=False)
    if done.returncode == 3:
        raise NotReady(t("Mac 自带识别不支持{0}，请换一个识别服务", _name(args[1]) or t("这种语言")))
    if done.returncode == 4:
        lang_name = _name(args[1])
        raise NotReady(
            t("还没下载{0}语音包，请在菜单「设置」里下载", lang_name)
            if lang_name
            else t("还没下载任何语音包，请在菜单「设置」里下载")
        )
    if done.returncode:
        raise ValueError(f"system speech exit {done.returncode}")
    return json.loads(done.stdout.splitlines()[-1])


def languages():
    """支持的语言和各自的状态：installed 已装，supported 要先下载。系统太旧时是空的。"""
    return _run("list")["languages"] if tool() else {}


def ready(language):
    """能不能马上用。没指定语言时，装了任何一种就能用。"""
    with contextlib.suppress(OSError, ValueError, KeyError, subprocess.SubprocessError):
        known = languages()
        if language in (None, "", "auto"):
            return "installed" in known.values()
        return known.get(language) == "installed"
    return False


def install(language, listen=None):
    """让系统下载语音包。包由系统统一存放，几个应用共用一份。"""
    if (path := tool()) is None:
        raise NotReady(t("Mac 自带识别要 macOS 26 或更新的系统"))
    last = {}
    with subprocess.Popen([path, "install", language], stdout=subprocess.PIPE) as process:
        for line in process.stdout:
            last = json.loads(line)
            if listen and "progress" in last:
                lang_name = _name(language)
                pct = int(last["progress"] * 100)
                listen(
                    "running",
                    t("下载{0}语音包 {1}%", lang_name, pct) if lang_name else t("下载语音包 {0}%", pct),
                )
    if process.returncode == 3:
        raise NotReady(t("Mac 自带识别不支持{0}", _name(language) or t("这种语言")))
    if process.returncode or last.get("status") != "installed":
        raise UserError(t("语音包没有下载完，请检查网络和磁盘空间后再试"))
    return last


# 规则和 system-speech/main.swift 的 Listener 一致。实测真人说话在 0.75 以上，杂音和倒放的声音在 0.6 以下；
# 对的语言多在 0.85 以上，用别的语言硬听也能到 0.75。
SURE, LEAD = 0.7, 0.1  # 换成另一种语言，要有这么大把握，还要比原来的高这么多
STRICT, LOOSE = 0.8, 0.65  # 一句话的把握低于这个数就要查。连着查几次都没错以后放宽
TRUST = 3


def _file(samples, language, vocabulary, timeout):
    with tempfile.TemporaryDirectory(prefix="hearlate-") as folder:
        path = Path(folder, "audio.wav")
        with wave.open(str(path), "wb") as w:
            w.setparams((1, 2, SR, 0, "NONE", "NONE"))
            w.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
        return _run("file", language or "auto", str(path), vocabulary=vocabulary, timeout=timeout)


def _tidy(found, offset=0.0):
    return [
        {
            "text": w["text"],
            "start": offset + float(w["start"]),
            "end": offset + float(w["end"]),
            "sure": float(w.get("sure", 1)),
        }
        for w in found
    ]


def _owner(word, regions):
    """这个词算哪一句的，返回第几句。每个词都要有归属，不然换掉一句时会丢字。

    系统给的时间不太准：一句话最后一个词有时一直拖到下一句，第一个词有时从停顿里就开始了。
    """
    start, end = word["start"], word["end"]
    after = next((i for i, (_, b) in enumerate(regions) if start < b), len(regions) - 1)
    a, _ = regions[after]
    if start >= a - 0.1 or end > a or after == 0:
        return after
    return after if a - end < start - regions[after - 1][1] else after - 1


def _quality(words, region):
    """这一句认得有多大把握。认出来的字占不到一半时间，也算没听懂。"""
    a, b = region
    seconds = [max(0.01, min(w["end"], b) - max(w["start"], a)) for w in words]
    total = sum(w["sure"] * s for w, s in zip(words, seconds, strict=True))
    return total / max(sum(seconds), 0.5 * (b - a)) if words else 0.0


class _SecondLook:
    """没听懂的几句，让系统在已装的几种语言里重新挑一种再认。"""

    SHORT = 1.2  # 比这还短的不单独拿去认，跟着旁边的一起

    def __init__(self, audio, words, language, vocabulary, timeout):
        self.audio, self.language = audio, language
        self.options = (vocabulary, timeout)
        self.confirmed = 0
        self.regions = pcm.speech_regions(audio)
        self.said = self.split(words)
        self.extra = [] if self.regions else words

    def split(self, words):
        """按句分开：{第几句: [词]}。"""
        out = {}
        for w in words if self.regions else ():
            out.setdefault(_owner(w, self.regions), []).append(w)
        return out

    def words(self):
        return sorted(
            [*self.extra, *(w for ws in self.said.values() for w in ws)], key=lambda w: w["start"]
        )

    def quality(self, i, said=None):
        return _quality((self.said if said is None else said).get(i, []), self.regions[i])

    def long(self, i):
        a, b = self.regions[i]
        return b - a >= self.SHORT

    def run(self):
        weak = [i for i in range(len(self.regions)) if self.quality(i) < STRICT]
        for a, b in pcm.group_chunks([self.regions[i] for i in weak if self.long(i)], self.audio):
            inside = [i for i in weak if self.regions[i][0] < b and self.regions[i][1] > a]
            if self.confirmed >= TRUST and all(self.quality(i) >= LOOSE for i in inside if self.long(i)):
                continue
            left = self.again(a, b, inside)
            if len(inside) > 1:  # 挨着的几句可能不是同一种语言，剩下的一句一句来
                for i in left:
                    self.again(*self.regions[i], [i])

    def again(self, a, b, inside):
        """重新认 a 到 b 这一段，返回还是没听懂的那几句。"""
        found = _file(self.audio[int(a * SR) : int(b * SR)], "auto", *self.options)
        sure, spoken = found.get("sure", 0), found.get("language")
        same = spoken == self.language
        self.confirmed = self.confirmed + 1 if same and sure >= LOOSE else 0
        if sure < SURE or sum(c.isalpha() for w in found["words"] for c in w["text"]) < 4:
            return []  # 多半是杂音，逐句再查也没用
        better = same or sure >= found.get("scores", {}).get(self.language, 0) + LEAD
        said, left = self.split(_tidy(found["words"], a)), []
        for i in inside:
            now = self.quality(i)
            if better and self.quality(i, said) >= max(LOOSE, now + LEAD):
                self.said[i] = said[i]
            elif now < LOOSE and self.long(i):
                left.append(i)
        return left


def transcribe(audio, language, vocabulary="", timeout=120):
    """返回带时间的词，格式和云端识别一样。

    说的不是所选语言时，系统识别要么一声不响地什么都不给，要么给几个乱拼的词，把握都很低。
    这些地方用已装的其他语言再认一次，明显更像才换掉，免得把杂音当成话。
    """
    audio = np.asarray(audio, dtype=np.float32)
    found = _file(audio, language, vocabulary, timeout)
    look = _SecondLook(
        audio, _tidy(found["words"]), found.get("language") or language, vocabulary, timeout
    )
    try:
        look.run()
    except (OSError, ValueError, KeyError, UserError, subprocess.SubprocessError) as exc:
        log("finalize", f"system speech second look failed: {describe(exc)}")  # 已经换好的照样用
    return [{k: w[k] for k in ("text", "start", "end")} for w in look.words()]
