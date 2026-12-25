# Hearlate

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.md) · **English**

Hearlate shows live Simplified Chinese captions for whatever your computer is playing, and turns the meeting into a bilingual transcript and Chinese minutes afterwards. It is built for Chinese speakers who sit in meetings held in English, Portuguese or Spanish.

There is a macOS menu bar app and a separate [Windows client](windows/). Both record system audio directly, so no bot joins the call.

![Caption window with the previous line, the current translation and the original text](docs/caption-full.png)

> **The interface is in Chinese, and Simplified Chinese is the only target language for now.** This page gives the Chinese label next to each English description.

**Get consent from the participants before you record.** System audio includes every app that is playing sound, so close other players and notifications, and use headphones if you can. No API keys, models, signing certificates or sample recordings are included.

| | macOS | Windows |
| --- | --- | --- |
| Live captions | xAI, reconnects when the connection drops, or switches to the optional local recognition | xAI, reconnects when the connection drops |
| Translation and minutes | DeepSeek by default, or a compatible endpoint | DeepSeek |
| Recording | Microphone and system audio on separate tracks, exported as stereo M4A | System audio and optional microphone, stereo WAV |
| Archive | Word, plain text, HTML page with playback | Plain text, HTML page with playback |
| Install | Download a DMG, nothing else needed | Download an installer, nothing else needed |

Meeting languages: automatic detection, English, Portuguese, Spanish and Chinese.

## macOS

You need an Apple Silicon Mac with macOS 14.4 or later. You do not need Python, FFmpeg or the command line tools.

1. Download the file ending in `macOS-arm64.dmg` from the [latest release](https://github.com/inkharbor7665/Hearlate/releases/latest), open it, and drag Hearlate to the Applications folder.
2. Double-click Hearlate. The app is not notarized by Apple yet, so macOS says it cannot verify it. Click Done.
3. Open System Settings → Privacy & Security, scroll to the bottom, and click Open Anyway next to Hearlate. You only do this the first time.
4. A settings window opens. Enter your two API keys and click 「保存并检查」 (Save and check). The app then lives in the menu bar as 「译」.

The 「获取密钥」 (Get a key) buttons open the provider's site. The xAI key is for speech recognition and the DeepSeek key is for translation and minutes. Both are paid services that need your own account. Keys are stored in the macOS Keychain.

**Optional local recognition.** Click 「安装」 (Install) in the settings window to download about 2 GB of speech recognition files. It needs 6 GB of free space. Captions then continue when the connection drops, and you can run meetings without an xAI key.

To update, quit the app and replace it with the new version. Your meetings, settings and keys are kept. macOS may ask you to approve the app and its recording permissions again.

To install from source, you only need the Xcode command line tools (`xcode-select --install`). This installs to `~/Applications/Hearlate.app` without administrator rights, and stops if that app already exists:

```bash
./install.sh
```

### Running a meeting

1. Open the app and click 「译」 in the menu bar. Allow microphone and system audio recording when macOS asks.
2. Pick the meeting language under 「会议语言」. You can keep a glossary per customer under 「客户词库」.
3. Click 「开始会议…」 (Start meeting) and enter an optional name and extra terms. The floating window shows only the system audio side. Click a caption to scroll back through the meeting.
4. Click 「结束会议」 (End meeting) and wait for processing. 「打开会议记录文件夹」 opens the archive folder.

Each archive has the Chinese minutes and the bilingual transcript as Word files, a plain text transcript, the recording, and an HTML page where clicking a timestamp plays that moment. In the M4A file the left channel is your microphone and the right channel is system audio. Check the recording itself for amounts, dates, commitments and who said what.

## Windows

1. Download the file ending in `Windows-x64.exe` from the [latest release](https://github.com/inkharbor7665/Hearlate/releases/latest) and run it. It does not need administrator rights.
2. The installer is not code-signed. If Windows says it protected your PC, click More info → Run anyway.
3. Enter your xAI and DeepSeek keys in the app.

The keys are stored with Electron's `safeStorage`, and the app refuses to save them if system encryption is unavailable. Meetings are saved to `Hearlate` in your Documents folder. The Windows client does not read the macOS configuration and has no local recognition.

To run it from source, you need Node.js 22. In PowerShell, from the project root:

```powershell
Set-Location windows
npm ci
npm start
```

## Where your data goes

- With xAI, live recognition sends system audio and your glossary. Processing after the meeting sends speech segments from both tracks and the glossary. These services may charge you by usage.
- **Switching recognition to local Whisper does not make the app fully offline.** Translation and minutes still go to the online translation service, which can receive the transcript, context, glossary, meeting name and times.
- Recordings, transcripts and archives stay on your computer. Hearlate does not encrypt them.
- On macOS, if translation or minutes fail, the original recording is kept and you can process the meeting again from the menu.

## More documentation

Configuration, custom paths, troubleshooting and the source code map are in the [Chinese README](README.md). If you need something there in English, please open an issue.

To run the tests or send a change, see [CONTRIBUTING.md](CONTRIBUTING.md). Security reports go through [SECURITY.md](SECURITY.md). Changes are listed in the [changelog](CHANGELOG.md), in Chinese.

## License

[MIT](LICENSE). Third-party components, models and cloud services have their own terms.
