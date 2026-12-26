#!/usr/bin/env bash
# 打包发布用的 DMG，写入 dist/。
set -euo pipefail
umask 022
cd "$(dirname "$0")"
TEMP="$(mktemp -d "${TMPDIR:-/tmp}/meeting-package.XXXXXXXX")"
trap 'rm -r "$TEMP"' EXIT
APP="$(TMPDIR="$TEMP" ./build.sh --with-runtime)"
VERSION="$(plutil -extract CFBundleShortVersionString raw "$APP/Contents/Info.plist")"
mkdir "$TEMP/disk"
ditto "$APP" "$TEMP/disk/Hearlate.app"
codesign --verify --strict "$TEMP/disk/Hearlate.app"
ln -s /Applications "$TEMP/disk/应用程序"
cat >"$TEMP/disk/第一次打开请看.txt" <<'TEXT'
1. 把 Hearlate 拖进旁边的「应用程序」。
2. 到「应用程序」里双击 Hearlate。系统会提示无法验证它，点「完成」。
   这个应用还没有做苹果公证，所以第一次要你手动放行。
3. 打开「系统设置 → 隐私与安全性」，拉到最下面，在 Hearlate 旁边点「仍要打开」，再输入开机密码。
4. 打开后可先点「体验示例会议」，不需要密钥或录音权限。准备使用默认云服务时，在「开会前检查」里点「去设置」，填好密钥，点「保存并测试」。以后双击就能打开，图标是屏幕右上角的「译」。

请只从 https://github.com/inkharbor7665/Hearlate/releases 下载。
TEXT
mkdir -p dist
OUTPUT="dist/Hearlate-$VERSION-macOS-arm64.dmg"
hdiutil create -quiet -ov -volname Hearlate -srcfolder "$TEMP/disk" -fs HFS+ -format UDZO "$OUTPUT"
hdiutil verify -quiet "$OUTPUT"
echo "$OUTPUT"
