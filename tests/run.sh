#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-tests.XXXXXXXX")"
trap 'rm -r "$TEMP"' EXIT

RUNTIME="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
PYTHON="${MEETING_PYTHON:-$RUNTIME/venv/bin/python}"
if [[ ! -x "$PYTHON" && -z "${MEETING_PYTHON:-}" ]]; then PYTHON=python3; fi
unset MEETING_SPEECH_TOOL XAI_API_KEY DEEPSEEK_API_KEY MEETING_OUTPUT_DIR MEETING_LOG_DIR MEETING_VOCAB
export MEETING_HOME="$TEMP/home" MEETING_KEEP_RAW=1 HF_HUB_OFFLINE=1
# 临时钥匙串，不碰个人钥匙串，也不会加进系统的搜索列表
export MEETING_KEYCHAIN="$TEMP/test.keychain-db"
security create-keychain -p test "$MEETING_KEYCHAIN"
if ! "$PYTHON" -IB -c 'import numpy' 2>/dev/null; then
  if [[ -z "${MEETING_PYTHON:-}" ]] && command -v uv >/dev/null; then
    uv venv --offline --python python3 "$TEMP/venv"
    PYTHON="$TEMP/venv/bin/python"
    uv pip install --offline --python "$PYTHON" 'numpy>=1.26,<3'
  else
    echo "请设置 MEETING_PYTHON 为安装了 NumPy 的 Python 解释器路径。" >&2
    exit 1
  fi
fi
# 三组测试互不相干，同时跑。输出按顺序显示
SWIFT=(swiftc -swift-version 5 -target arm64-apple-macosx14.4 -D MEETING_TEST -parse-as-library ./*.swift UI/*.swift)
run() { "$@" >"$TEMP/$NAME.log" 2>&1 & JOBS+=("$!:$NAME"); }
live() { "${SWIFT[@]}" tests/LiveTests.swift -o "$TEMP/LiveTests" && "$TEMP/LiveTests"; }
speech() { "${SWIFT[@]}" tests/SpeechTests.swift -o "$TEMP/SpeechTests" && MEETING_HOME="$TEMP/speech-home" MEETING_KEYCHAIN="$TEMP/speech.keychain-db" "$TEMP/SpeechTests"; }
JOBS=()
security create-keychain -p test "$TEMP/speech.keychain-db"
NAME=界面和字幕 run live
NAME=实时识别和翻译 run speech
NAME=后端 run "$PYTHON" -IB -m unittest discover -s tests -v
FAILED=0
for job in "${JOBS[@]}"; do
  if wait "${job%%:*}"; then result=通过; else result=没通过; FAILED=1; fi
  echo "== ${job#*:}"
  cat "$TEMP/${job#*:}.log"
  echo "== ${job#*:}：$result"
done
exit "$FAILED"
