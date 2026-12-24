"""本机实测。参数为已有的双声道会议音频和起始秒，只输出统计量。"""

import difflib
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from unittest.mock import patch

from meeting_translate import config
from meeting_translate import pipeline as f
from meeting_translate import quality as q
from meeting_translate import transcription as stt


def compare(p, start):
    cfg = config.load_config()
    cfg.update(final_asr="whisper", whisper_model=stt.local.model_path(cfg), vocabulary="")
    cfg["ffmpeg"] = config.executable(cfg["ffmpeg"])
    state = stt.RecognitionState()
    with tempfile.TemporaryDirectory() as d, patch.dict("os.environ", MEETING_HOME=d, MEETING_LOG_DIR=d):
        for ch, name in [(0, "mic"), (1, "system")]:
            out = d + "/" + name + ".wav"
            subprocess.run(
                [
                    config.executable(cfg["ffmpeg"]),
                    "-v",
                    "error",
                    "-ss",
                    start,
                    "-i",
                    p,
                    "-t",
                    "30",
                    "-af",
                    f"pan=mono|c0=c{ch}",
                    "-ar",
                    "16000",
                    "-fflags",
                    "+bitexact",
                    out,
                ],
                check=True,
            )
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
