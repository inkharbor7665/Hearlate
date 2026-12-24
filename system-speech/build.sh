#!/usr/bin/env bash
# 编译 Mac 自带识别用的小程序。参数是输出路径。
# 需要 macOS 26 以上的 SDK。SDK 太旧时跳过，应用照常能用，只是少这个选项。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?用法: system-speech/build.sh <输出路径>}"
SDK="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 0)"
if [[ "${SDK%%.*}" -lt 26 ]]; then
  echo "SDK $SDK 太旧，跳过 Mac 自带识别（需要 macOS 26 以上的 SDK）" >&2
  exit 0
fi
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macosx26.0 \
  Sentences.swift system-speech/main.swift -o "$OUT"
