#!/usr/bin/env bash
# 从源码构建完整应用并安装全新副本，绝不替换现有应用。
set -euo pipefail
umask 077
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# == 1 && "$1" != --with-local ) ]]; then
  echo "用法: ./install.sh [--with-local]" >&2
  echo "--with-local 同时安装可选的本机识别（约下载 2 GB），也可以以后在应用的「设置」里装。" >&2
  exit 2
fi
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo "本脚本需要 Apple Silicon Mac。" >&2
  exit 1
fi
DEST="${MEETING_INSTALL_DIR:-$HOME/Applications}"
TARGET="$DEST/Hearlate.app"
if [[ -e "$TARGET" || -L "$TARGET" ]]; then
  echo "目标已存在，未覆盖。请先移走 $TARGET 或选择其他安装目录。" >&2
  exit 1
fi
if ! command -v swiftc >/dev/null || ! xcode-select -p >/dev/null 2>&1; then
  echo "缺少 Xcode 命令行工具。请先运行 xcode-select --install，装好后再试。" >&2
  exit 1
fi
TMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-install.XXXXXXXX")"
trap 'rm -r "$TMP"' EXIT
APP="$(TMPDIR="$TMP" ./build.sh --with-runtime)"
mkdir -p "$DEST"
# mkdir 仅在目标不存在时成功，避免两个安装进程互相覆盖。
mkdir "$TARGET"
if ! ditto "$APP" "$TARGET" || ! codesign --verify --strict "$TARGET"; then
  echo "复制或签名校验失败，请检查新建的 $TARGET" >&2
  exit 1
fi
echo "已安装到 $TARGET"
if [[ "${1:-}" == --with-local ]]; then
  "$TARGET/Contents/Resources/python/bin/python3.12" -IB "$TARGET/Contents/Resources/py/install_local.py"
fi
