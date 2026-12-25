#!/usr/bin/env bash
# 只在新的临时目录构建。标准输出仅包含应用路径，供 install.sh 使用。
set -euo pipefail
cd "$(dirname "$0")"
if [[ $# -gt 1 || ( $# == 1 && "$1" != --dry && "$1" != --with-runtime ) ]]; then
  echo "用法: ./build.sh [--dry | --with-runtime]" >&2
  echo "默认和 --dry 只编译，不含 Python，用来快速检查。--with-runtime 构建可以直接使用的完整应用。" >&2
  exit 2
fi

APP_NAME=Hearlate
BUNDLE_ID=org.hearlate.app
BUILD_DIR="$(mktemp -d "${TMPDIR:-/tmp}/meeting-build.XXXXXXXX")"
APP="$BUILD_DIR/$APP_NAME.app"
PY_DIR="$APP/Contents/Resources/py"
mkdir -p "$APP/Contents/MacOS" "$PY_DIR/meeting_translate"

swiftc -O -parse-as-library -swift-version 5 -target arm64-apple-macosx14.4 \
  MeetingTranslate.swift Settings.swift Configuration.swift LiveRouting.swift Glossary.swift CaptionHistory.swift \
  -o "$APP/Contents/MacOS/$APP_NAME"

cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.2.3</string>
    <key>CFBundleVersion</key><string>6</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSMicrophoneUsageDescription</key>
    <string>Hearlate 要录下你在会议里说的话，用来整理会议全文。</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Hearlate 要录下电脑里播放的会议声音（对方说的话），用来实时翻译和整理会议全文。</string>
</dict>
</plist>
PLIST

cp -X LICENSE "$APP/Contents/Resources/"
cp -X live_worker.py finalize.py install_local.py requirements-local.txt "$PY_DIR/"
cp -X meeting_translate/*.py meeting_translate/defaults.json "$PY_DIR/meeting_translate/"
if [[ "${1:-}" == --with-runtime ]]; then ./runtime.sh "$APP/Contents/Resources/python"; fi
plutil -lint "$APP/Contents/Info.plist" >&2
codesign --sign "${MEETING_SIGN_ID:--}" --timestamp=none "$APP" >&2
codesign --verify --strict "$APP" >&2
printf '%s\n' "$APP"
