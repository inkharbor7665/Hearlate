# ruff: noqa: E402
"""本机实测。参数为已有的双声道会议音频和起始秒，只输出统计量。"""

import difflib
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from meeting_translate import config

config.use_local_packages()
import numpy as np

from meeting_translate import pipeline as f
from meeting_translate import quality as q
from meeting_translate import transcription as stt
from meeting_translate.audio import AFCONVERT, SR


def compare(p, start):
    cfg = config.load_config()
    cfg.update(final_asr="whisper", whisper_model=stt.local.model_path(cfg), vocabulary="")
    state = stt.RecognitionState()
    with tempfile.TemporaryDirectory() as d, patch.dict("os.environ", MEETING_HOME=d, MEETING_LOG_DIR=d):
        both = d + "/both.wav"
        subprocess.run([AFCONVERT, "-f", "WAVE", "-d", f"LEI16@{SR}", p, both], check=True)
        with wave.open(both) as source:
            source.setpos(int(float(start) * SR))
            pcm = np.frombuffer(source.readframes(30 * SR), dtype="<i2").reshape(-1, 2)
        for ch, name in [(0, "mic"), (1, "system")]:
            with wave.open(d + "/" + name + ".wav", "wb") as out:
                out.setnchannels(1)
                out.setsampwidth(2)
                out.setframerate(SR)
                out.writeframes(pcm[:, ch].tobytes())
        st = f.Status(d)
        t = time.time()
        theirs = stt.transcribe_channel(cfg, d + "/system.wav", cfg["language"], "对方", st, state)
        mine = stt.transcribe_channel(cfg, d + "/mic.wav", cfg["language"], "我", st, state)
        before = stt.transcribe_channel(
            dict(cfg, echo_reduction=False), d + "/mic.wav", cfg["language"], "我", st, state
        )
        after = q.filter_speakers(mine, theirs, state.echo)

        def dup(lines):
            a = " ".join(x["text"] for x in lines).lower()
            b = " ".join(x["text"] for x in theirs).lower()
            return len(a), difflib.SequenceMatcher(None, a, b, autojunk=False).find_longest_match().size

        print(
            "timing",
            time.time() - t,
            "remote segments",
            len(theirs),
            "mic before/after length and longest overlap",
            dup(before),
            dup(after),
            "echo blocks",
            len(state.echo),
        )


if __name__ == "__main__":
    compare(*sys.argv[1:])
