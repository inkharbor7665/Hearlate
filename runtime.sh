#!/usr/bin/env bash
# 准备随应用打包的 Python：固定版本、校验哈希、去掉用不到的部分。只写入指定的新目录。
# 换 Python 的次版本号后，用户装过的本机识别组件要重装一次（见 config.local_packages）。
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# != 1 || -e "$1" ]]; then
  echo "用法: ./runtime.sh <尚不存在的目录>" >&2
  exit 2
fi
VERSION=3.12.16
RELEASE=20261215
SHA256=608715a9847420a9928bdf8d2fb8138b85fdd688880a5f957c25513160597255
NAME="cpython-$VERSION+$RELEASE-aarch64-apple-darwin-install_only_stripped.tar.gz"
URL="https://github.com/astral-sh/python-build-standalone/releases/download/$RELEASE/${NAME/+/%2B}"

CACHE="${MEETING_BUILD_CACHE:-$HOME/Library/Caches/Hearlate-build}"
ARCHIVE="$CACHE/$NAME"
matches() { [[ "$(shasum -a 256 "$1" | cut -d' ' -f1)" == "$SHA256" ]]; }
if [[ ! -f "$ARCHIVE" ]] || ! matches "$ARCHIVE"; then
  mkdir -p "$CACHE"
  echo "下载 Python ${VERSION}（约 22 MB）" >&2
  PART="$(mktemp "$CACHE/download.XXXXXXXX")"
  trap 'rm -f "$PART"' EXIT
  if [[ -t 2 ]]; then SHOW=(--progress-bar); else SHOW=(-sS); fi
  curl -fL --retry 3 "${SHOW[@]}" -o "$PART" "$URL"
  matches "$PART" || { echo "Python 安装包校验失败，已停止。" >&2; exit 1; }
  mv "$PART" "$ARCHIVE"
fi

mkdir -p "$1"
tar -xzf "$ARCHIVE" -C "$1" --strip-components 1
PYTHON="$1/bin/python3.12"
"$PYTHON" -IB -m pip install --quiet --disable-pip-version-check --no-compile --only-binary :all: \
  --require-hashes -r requirements.txt >&2

# 图形界面、开发和测试用的部分，应用都用不到。pip 留着，安装本机识别时要用。
LIB="$1/lib/python3.12"
rm -rf "$1/include" "$1/share" "$1"/lib/{tcl*,tk*,itcl*,thread*,libtcl*,pkgconfig,libpython3.12.dylib} \
  "$LIB"/{ensurepip,idlelib,lib2to3,pydoc_data,tkinter,turtledemo,turtle.py,config-3.12-darwin} \
  "$LIB"/lib-dynload/{_tkinter,_curses,_curses_panel,_xxtestfuzz}.*.so
find "$1/bin" -mindepth 1 ! -name python3.12 -delete
find "$LIB/site-packages/numpy" -type d -name tests -prune -exec rm -rf {} +
find "$1" -type d -name __pycache__ -prune -exec rm -rf {} +
"$PYTHON" -IB -c 'import ctypes, numpy, sqlite3, ssl, wave, xml.etree.ElementTree, pip; numpy.fft.rfft([1, 2])'
