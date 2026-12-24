#!/usr/bin/env bash
# 安装全新副本，绝不替换现有应用。
set -euo pipefail
umask 077
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# == 1 && "$1" != --offline ) ]]; then
  echo "用法: ./install.sh [--offline]" >&2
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
for tool in swiftc codesign plutil textutil ditto; do
  command -v "$tool" >/dev/null || { echo "缺少 $tool" >&2; exit 1; }
done
PYTHON="${PYTHON_BIN:-python3}"
"$PYTHON" -IB -c 'import sys; sys.exit(0 if sys.version_info >= (3,10) else "需要 Python 3.10 或更新版本")'
TMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-install.XXXXXXXX")"
trap 'rm -r "$TMP"' EXIT
APP="$(TMPDIR="$TMP" ./build.sh)"
"$PYTHON" -IB setup_runtime.py "$@"
mkdir -p "$DEST"
# mkdir 仅在目标不存在时成功，避免两个安装进程互相覆盖。
mkdir "$TARGET"
if ! ditto "$APP" "$TARGET" || ! codesign --verify --strict "$TARGET"; then
  echo "复制或签名校验失败，请检查新建的 $TARGET" >&2
  exit 1
fi
echo "已安装到 $TARGET"
