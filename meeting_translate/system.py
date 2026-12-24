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
from . import cloud, providers
from .audio import SR
from .config import UserError, describe, log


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
    return providers.LANGUAGE_NAMES.get(language, "")


def _run(*args, vocabulary="", timeout=60):
    if (path := tool()) is None:
        raise NotReady("Mac 自带识别要 macOS 26 或更新的系统")
    env = {**os.environ, "MEETING_VOCAB": vocabulary}
    done = subprocess.run([path, *args], capture_output=True, env=env, timeout=timeout, check=False)
    if done.returncode == 3:
        raise NotReady(f"Mac 自带识别不支持{_name(args[1]) or '这种语言'}，请换一个识别服务")
    if done.returncode == 4:
        raise NotReady(f"还没下载{_name(args[1]) or '任何'}语音包，请在菜单「设置」里下载")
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
        raise NotReady("Mac 自带识别要 macOS 26 或更新的系统")
    last = {}
    with subprocess.Popen([path, "install", language], stdout=subprocess.PIPE) as process:
        for line in process.stdout:
            last = json.loads(line)
            if listen and "progress" in last:
                listen("running", f"下载{_name(language)}语音包 {int(last['progress'] * 100)}%")
    if process.returncode == 3:
        raise NotReady(f"Mac 自带识别不支持{_name(language) or '这种语言'}")
    if process.returncode or last.get("status") != "installed":
        raise UserError("语音包没有下载完，请检查网络和磁盘空间后再试")
    return last


SURE = 0.7  # 猜语言的把握。实测真人说话在 0.75 以上，杂音和倒放的声音在 0.6 以下


def _file(samples, language, vocabulary, timeout):
    with tempfile.TemporaryDirectory(prefix="hearlate-") as folder:
        path = Path(folder, "audio.wav")
        with wave.open(str(path), "wb") as w:
            w.setparams((1, 2, SR, 0, "NONE", "NONE"))
            w.writeframes((np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes())
        return _run("file", language or "auto", str(path), vocabulary=vocabulary, timeout=timeout)


def _hits(w, a, b):
    return w["start"] < b and w["end"] > a


def _tidy(found, offset=0.0):
    return [
        {"text": w["text"], "start": offset + float(w["start"]), "end": offset + float(w["end"])}
        for w in found
    ]


def _seconds(words):
    return sum(w["end"] - w["start"] for w in words)


def _guess(audio, chunks, vocabulary, timeout):
    """让系统自己猜语言，逐段再认一次。把握够大才采用，免得把杂音当成话。返回（起点，终点，语言，词）。"""
    for a, b in chunks:
        try:
            found = _file(audio[int(a * SR) : int(b * SR)], "auto", vocabulary, timeout)
        except (OSError, ValueError, KeyError, UserError, subprocess.SubprocessError) as exc:
            log("finalize", f"system speech second look failed: {describe(exc)}")
            return
        said = "".join(w["text"] for w in found["words"])
        if found.get("sure", 0) >= SURE and sum(c.isalpha() for c in said) >= 4:
            yield a, b, found.get("language"), _tidy(found["words"], a)


def transcribe(audio, language, vocabulary="", timeout=120):
    """返回带时间的词，格式和云端识别一样。

    说的不是所选语言时，系统识别多半一声不响地什么都不给，偶尔给几个乱拼的词。所以有人说话却没字的地方，
    用已装的其他语言再试；要是大半段都是别的语言，原来那几个词也重新认。
    """
    audio = np.asarray(audio, dtype=np.float32)
    words = _tidy(_file(audio, language, vocabulary, timeout)["words"])
    regions = [r for r in pcm.speech_regions(audio) if r[1] - r[0] >= 1.2]
    empty = [r for r in regions if not any(_hits(w, *r) for w in words)]
    more, other = [], []
    for _, _, spoken, found in _guess(audio, pcm.group_chunks(empty, audio), vocabulary, timeout):
        more += found
        if spoken != language:
            other += found
    if words and _seconds(other) > _seconds(words):
        rest = [r for r in regions if r not in empty]
        for a, b, spoken, found in _guess(audio, pcm.group_chunks(rest, audio), vocabulary, timeout):
            if spoken != language:
                words = [w for w in words if not _hits(w, a, b)] + found
    return sorted(words + more, key=lambda w: w["start"])
