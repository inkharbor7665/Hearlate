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
  *.swift UI/*.swift \
  -o "$APP/Contents/MacOS/$APP_NAME"

cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>en</string>
        <string>es</string>
        <string>pt-BR</string>
        <string>zh-Hans</string>
    </array>
    <key>CFBundleDisplayName</key><string>$APP_NAME</string>
    <key>CFBundleName</key><string>$APP_NAME</string>
    <key>CFBundleExecutable</key><string>$APP_NAME</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0.10</string>
    <key>CFBundleVersion</key><string>13</string>
    <key>LSMinimumSystemVersion</key><string>14.4</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSAppTransportSecurity</key><dict><key>NSAllowsLocalNetworking</key><true/></dict>
    <key>NSMicrophoneUsageDescription</key>
    <string>Hearlate records your voice during meetings to produce a complete transcript.</string>
    <key>NSAudioCaptureUsageDescription</key>
    <string>Hearlate records meeting audio playing on your Mac (the other side) for live translated captions and a full transcript.</string>
    <key>NSRemindersFullAccessUsageDescription</key>
    <string>When you click Send to Reminders, Hearlate adds meeting tasks to your default list. It only adds new reminders and never edits or deletes existing ones.</string>
    <key>NSCalendarsFullAccessUsageDescription</key>
    <string>Hearlate reads your current meeting to pre-fill its title and attendee names. Read-only — it never modifies your calendar.</string>
</dict>
</plist>
PLIST

mkdir -p "$APP/Contents/Resources"/{en,es,pt-BR,zh-Hans}.lproj
cat >"$APP/Contents/Resources/en.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "Hearlate records your voice during meetings to produce a complete transcript.";
"NSAudioCaptureUsageDescription" = "Hearlate records meeting audio playing on your Mac (the other side) for live translated captions and a full transcript.";
"NSRemindersFullAccessUsageDescription" = "When you click Send to Reminders, Hearlate adds meeting tasks to your default list. It only adds new reminders and never edits or deletes existing ones.";
"NSCalendarsFullAccessUsageDescription" = "Hearlate reads your current meeting to pre-fill its title and attendee names. Read-only — it never modifies your calendar.";
STRINGS
cat >"$APP/Contents/Resources/es.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "Hearlate graba tu voz durante las reuniones para generar la transcripción completa.";
"NSAudioCaptureUsageDescription" = "Hearlate graba el audio de la reunión que suena en tu Mac (la otra parte) para los subtítulos en vivo y la transcripción completa.";
"NSRemindersFullAccessUsageDescription" = "Al pulsar «Enviar a Recordatorios», Hearlate añade las tareas de la reunión a tu lista predeterminada. Solo crea nuevos elementos; nunca modifica ni borra los existentes.";
"NSCalendarsFullAccessUsageDescription" = "Hearlate consulta la reunión actual para rellenar el título y los asistentes. Es de solo lectura y nunca modifica tu calendario.";
STRINGS
cat >"$APP/Contents/Resources/pt-BR.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "O Hearlate grava sua voz durante as reuniões para gerar a transcrição completa.";
"NSAudioCaptureUsageDescription" = "O Hearlate grava o áudio da reunião reproduzido no seu Mac (o outro lado) para legendas traduzidas ao vivo e a transcrição completa.";
"NSRemindersFullAccessUsageDescription" = "Ao clicar em «Enviar para Lembretes», o Hearlate adiciona as tarefas da reunião à sua lista padrão. Ele só cria novos lembretes e nunca altera nem apaga os existentes.";
"NSCalendarsFullAccessUsageDescription" = "O Hearlate lê a reunião atual para preencher o título e os participantes. Somente leitura — nunca altera seu calendário.";
STRINGS
cat >"$APP/Contents/Resources/zh-Hans.lproj/InfoPlist.strings" <<'STRINGS'
"NSMicrophoneUsageDescription" = "Hearlate 要录下你在会议里说的话，用来整理会议全文。";
"NSAudioCaptureUsageDescription" = "Hearlate 要录下电脑里播放的会议声音（对方说的话），用来实时翻译和整理会议全文。";
"NSRemindersFullAccessUsageDescription" = "你点了「放进提醒事项」后，Hearlate 把会议待办加进默认列表。只新增，不改也不删已有的提醒。";
"NSCalendarsFullAccessUsageDescription" = "Hearlate 要看现在是哪场会议，用来自动填会议名称和参会人。只读，不会改日历。";
STRINGS

cp -X LICENSE assets/AppIcon.icns "$APP/Contents/Resources/"
cp -X hearlate.py live_worker.py local_translator.py finalize.py install_local.py requirements-local.txt "$PY_DIR/"
mkdir -p "$PY_DIR/review"
cp -X windows/review/*.{js,html,css} "$PY_DIR/review/"
cp -X meeting_translate/*.py meeting_translate/*.json meeting_translate/*.html "$PY_DIR/meeting_translate/"
if [[ "${1:-}" == --with-runtime ]]; then ./runtime.sh "$APP/Contents/Resources/python"; fi
# Mac 自带识别用的小程序。SDK 太旧时会跳过
system-speech/build.sh "$APP/Contents/MacOS/HearlateSpeech"
if [[ -f "$APP/Contents/MacOS/HearlateSpeech" ]]; then
  codesign --sign "${MEETING_SIGN_ID:--}" --timestamp=none "$APP/Contents/MacOS/HearlateSpeech" >&2
fi
# 免费路线的本机翻译小程序。同上
system-translate/build.sh "$APP/Contents/MacOS/HearlateTranslate"
if [[ -f "$APP/Contents/MacOS/HearlateTranslate" ]]; then
  codesign --sign "${MEETING_SIGN_ID:--}" --timestamp=none "$APP/Contents/MacOS/HearlateTranslate" >&2
fi
plutil -lint "$APP/Contents/Info.plist" "$APP/Contents/Resources"/*.lproj/InfoPlist.strings >&2
codesign --sign "${MEETING_SIGN_ID:--}" --timestamp=none "$APP" >&2
codesign --verify --strict "$APP" >&2
printf '%s\n' "$APP"
