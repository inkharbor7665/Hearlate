#!/usr/bin/env bash
# 编译系统翻译用的小程序。参数是输出路径。
# 需要 macOS 26 以上的 SDK。SDK 太旧时跳过，应用照常能用，只是免费路线没有译文。
set -euo pipefail
cd "$(dirname "$0")/.."
OUT="${1:?用法: system-translate/build.sh <输出路径>}"
SDK="$(xcrun --sdk macosx --show-sdk-version 2>/dev/null || echo 0)"
if [[ "${SDK%%.*}" -lt 26 ]]; then
  echo "SDK $SDK 太旧，跳过系统翻译（需要 macOS 26 以上的 SDK）" >&2
  exit 0
fi
swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macosx26.0 \
  system-translate/main.swift -o "$OUT"
