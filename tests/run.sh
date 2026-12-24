#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-tests.XXXXXXXX")"
trap 'rm -r "$TEMP"' EXIT

RUNTIME="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
PYTHON="${MEETING_PYTHON:-$RUNTIME/venv/bin/python}"
if [[ ! -x "$PYTHON" && -z "${MEETING_PYTHON:-}" ]]; then PYTHON=python3; fi
unset XAI_API_KEY DEEPSEEK_API_KEY MEETING_OUTPUT_DIR MEETING_LOG_DIR MEETING_VOCAB
export MEETING_HOME="$TEMP/home" MEETING_KEEP_RAW=1 HF_HUB_OFFLINE=1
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
swiftc -swift-version 5 -target arm64-apple-macosx14.4 -D MEETING_TEST -parse-as-library ./*.swift tests/LiveTests.swift -o "$TEMP/LiveTests"
"$TEMP/LiveTests"
"$PYTHON" -IB -m unittest discover -s tests -v
