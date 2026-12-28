#!/usr/bin/env bash
# 用法：bash tests/preview.sh [zh-Hans|en|es|pt-BR] [captions|light|dark]。不写参数就画中文界面的全部图片
set -euo pipefail
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-preview.XXXXXXXX")"
unset MEETING_OUTPUT_DIR MEETING_LOG_DIR
export MEETING_HOME="$TEMP/home" MEETING_KEYCHAIN="$TEMP/none.keychain-db" MEETING_UI_LANG="${1:-zh-Hans}"
PYTHON="${MEETING_PYTHON:-python3}"
if ! "$PYTHON" -IB -c 'import numpy, sys; sys.exit(sys.version_info < (3, 10))' 2>/dev/null; then
  if [[ -n "${MEETING_PYTHON:-}" ]]; then
    echo "MEETING_PYTHON 要指向装了 NumPy 的 Python 3.10 或以上版本。" >&2
    exit 1
  fi
  ./runtime.sh "$TEMP/python"
  PYTHON="$TEMP/python/bin/python3.12"
fi
mkdir "$MEETING_HOME"
"$PYTHON" -IB tests/preview_library.py
swiftc -target arm64-apple-macosx14.4 -parse-as-library -swift-version 5 -D MEETING_TEST -D PREVIEW ./*.swift UI/*.swift tests/Preview.swift -o "$TEMP/preview"
"$TEMP/preview" "$TEMP" ${2:+"$2"}
echo "预览目录 $TEMP"
