#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-tests.XXXXXXXX")"
trap 'rm -r "$TEMP"' EXIT

unset MEETING_SPEECH_TOOL XAI_API_KEY DEEPSEEK_API_KEY MEETING_OUTPUT_DIR MEETING_LOG_DIR MEETING_VOCAB
export MEETING_HOME="$TEMP/home" MEETING_KEEP_RAW=1 HF_HUB_OFFLINE=1 MEETING_UI_LANG=zh-Hans
# 临时钥匙串，不碰个人钥匙串，也不会加进系统的搜索列表
export MEETING_KEYCHAIN="$TEMP/test.keychain-db"
security create-keychain -p test "$MEETING_KEYCHAIN"
# 依次用：指定的 Python、装了 NumPy 的 python3、和发布版一样的自带 Python（首次要下载约 30 MB）
PYTHON="${MEETING_PYTHON:-python3}"
if ! "$PYTHON" -IB -c 'import numpy, sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; then
  if [[ -n "${MEETING_PYTHON:-}" ]]; then
    echo "MEETING_PYTHON 要指向装了 NumPy 的 Python 3.10 或以上版本。" >&2
    exit 1
  fi
  ./runtime.sh "$TEMP/python"
  PYTHON="$TEMP/python/bin/python3.12"
fi
# 四组测试互不相干，同时跑。输出按顺序显示
SWIFT=(swiftc -swift-version 5 -target arm64-apple-macosx14.4 -D MEETING_TEST -parse-as-library ./*.swift UI/*.swift)
run() { "$@" >"$TEMP/$NAME.log" 2>&1 & JOBS+=("$!:$NAME"); }
live() { "${SWIFT[@]}" tests/LiveTests.swift -o "$TEMP/LiveTests" && "$TEMP/LiveTests"; }
speech() { "${SWIFT[@]}" tests/SpeechTests.swift -o "$TEMP/SpeechTests" && MEETING_HOME="$TEMP/speech-home" MEETING_KEYCHAIN="$TEMP/speech.keychain-db" "$TEMP/SpeechTests"; }
recording() { "${SWIFT[@]}" tests/RecordingTests.swift -o "$TEMP/RecordingTests" && MEETING_HOME="$TEMP/recording-home" "$TEMP/RecordingTests"; }
JOBS=()
security create-keychain -p test "$TEMP/speech.keychain-db"
NAME=界面和字幕 run live
NAME=实时识别和翻译 run speech
NAME=录音 run recording
NAME=后端 run "$PYTHON" -IB -m unittest discover -s tests -v
FAILED=0
for job in "${JOBS[@]}"; do
  if wait "${job%%:*}"; then result=通过; else result=没通过; FAILED=1; fi
  echo "== ${job#*:}"
  cat "$TEMP/${job#*:}.log"
  echo "== ${job#*:}：$result"
done
exit "$FAILED"
