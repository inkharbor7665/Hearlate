#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-preview.XXXXXXXX")"
export MEETING_HOME="$TEMP/home" MEETING_KEYCHAIN="$TEMP/none.keychain-db"
swiftc -target arm64-apple-macosx14.4 -parse-as-library -swift-version 5 -D MEETING_TEST -D PREVIEW ./*.swift UI/*.swift tests/Preview.swift -o "$TEMP/preview"
"$TEMP/preview" "$TEMP"
echo "预览目录 $TEMP"
