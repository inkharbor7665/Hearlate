#!/usr/bin/env bash
# 拼出线上的目录：官网在根目录，示例会议在 demo/。用法：bash site/stage.sh 输出目录
set -euo pipefail
mkdir -p "$1/demo" "$1/fonts"
OUT="$(cd "$1" && pwd)"
cd "$(dirname "$0")/.."
cp LICENSE site/index.html site/style.css site/main.js "$OUT/"
cp -R site/img "$OUT/"
cp site/fonts/*.woff2 site/fonts/OFL.txt "$OUT/fonts/"
cp LICENSE windows/review/index.html windows/review/*.css windows/review/*.js "$OUT/demo/"
touch "$OUT/.nojekyll"
