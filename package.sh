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
ln -s /Applications "$TEMP/disk/Applications"
cat >"$TEMP/disk/Start Here - 首次使用.txt" <<'TEXT'
Hearlate for Mac · Apple Silicon · macOS 14.4+

简体中文
1. 对照发布页的 SHA256SUMS.txt 校验下载文件，再把 Hearlate 拖进旁边的 Applications 文件夹。
2. 到「应用程序」里双击 Hearlate。系统会提示无法验证它，点「完成」。
   这个应用还没有做苹果公证，所以第一次要你手动放行。
3. 打开「系统设置 → 隐私与安全性」，拉到最下面，在 Hearlate 旁边点「仍要打开」，再输入开机密码。
4. 打开后可先点「体验示例会议」，不需要密钥或录音权限。支持的 macOS 26 及以上设备可选「免费」下载语言包，也可以在「自带 API」中验证一把 xAI Grok 密钥。录音前请征得参会者同意。

English
1. Drag Hearlate to Applications and open it there.
2. This build is not notarized. Verify your download against SHA256SUMS.txt on the release page. If macOS cannot verify the developer, click Done, then open System Settings → Privacy & Security and choose Open Anyway for Hearlate.
3. Try a sample meeting without keys or recording permissions. Get consent before recording a call.

Español
1. Arrastra Hearlate a Aplicaciones y ábrelo desde allí.
2. Esta versión no está notarizada. Comprueba la descarga con SHA256SUMS.txt. Si macOS no puede verificar al desarrollador, pulsa Aceptar o Listo y ve a Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente para Hearlate.
3. Prueba una reunión de ejemplo sin claves ni permisos de grabación. Pide el consentimiento de los participantes antes de grabar.

Português (Brasil)
1. Arraste o Hearlate para Aplicativos e abra o app nessa pasta.
2. Esta versão ainda não foi autenticada pela Apple. Confira o arquivo baixado com SHA256SUMS.txt. Se o macOS não conseguir verificar o desenvolvedor, clique em OK e acesse Ajustes do Sistema → Privacidade e Segurança → Abrir Mesmo Assim para o Hearlate.
3. Experimente a reunião de exemplo sem chaves nem permissões de gravação. Peça o consentimento dos participantes antes de gravar.

https://github.com/inkharbor7665/Hearlate/releases
TEXT
mkdir -p dist
OUTPUT="dist/Hearlate-$VERSION-macOS-arm64.dmg"
hdiutil create -quiet -ov -volname Hearlate -srcfolder "$TEMP/disk" -fs HFS+ -format UDZO "$OUTPUT"
hdiutil verify -quiet "$OUTPUT"
echo "$OUTPUT"
