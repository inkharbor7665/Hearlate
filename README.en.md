# Hearlate

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.md) · **English**

Hearlate shows live translated captions for whatever your computer is playing, in Simplified Chinese by default, and turns the meeting into a bilingual transcript and minutes afterwards. It is built for Chinese speakers who sit in meetings held in English, Portuguese or Spanish.

There is a macOS menu bar app and a separate [Windows client](windows/). Both record system audio directly, so no bot joins the call.

**Try & download**　[Live interactive demo](https://inkharbor7665.github.io/Hearlate/?lang=en) · [macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.3.0/Hearlate-1.3.0-macOS-arm64.dmg) · [Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.3.0/Hearlate-1.3.0-Windows-x64.exe) · [Offline demo ZIP](https://github.com/inkharbor7665/Hearlate/releases/download/v1.3.0/Hearlate-1.3.0-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.3.0/SHA256SUMS.txt)

## Try a negotiation in one minute

Open the **[live browser demo](https://inkharbor7665.github.io/Hearlate/?lang=en)** (with an EN / 中文 toggle), click 「体验示例会议」 (Try a sample meeting) inside the app, or unzip the offline demo and open `index.html`. No install, API key, or recording permissions are needed. The two fictional Portuguese conversations have preset English and Chinese subtitles. Local rules extract the minutes and tasks. Playback uses an installed local voice when available, and captions alone otherwise. Changes to the demo reset on close.

1. Press **Play demo** (「播放示例」). Does Ana's BRL 48,500 quote include freight?
2. Search for `freight` (or `frete`) across both meetings. Compare the first quote, payment terms and delivery dates.
3. Open **Tasks** (「待办」) and click a timestamp to check who promised to send the contract.

![A side-by-side review of two fictional meetings in Portuguese and Chinese](docs/review.png)

For your own meetings, open 「商务核对」 (Business review) and select one or two processed meetings. Inspect prices, quantities, payment terms and commitments. Local rules flag possible mismatches in dates, amounts, currencies and units. Verify details against the recording using the timestamp links. Task changes persist locally. Select a customer's glossary before recording, keeping in mind that cloud providers can receive selected terms.

## Live captions and meeting library

![Caption window with the previous line, the current translation and the original text](docs/caption-full.png)

The main window lists every meeting. Click a green timestamp to play the recording from that moment.

![Main window with the meeting list, minutes, talk time and player](docs/main-window.png)

> **The interface is in Chinese.** On macOS you can translate into other languages, not only Simplified Chinese. This page gives the Chinese label next to each English description.

**Get consent from the participants before you record.** System audio includes every app that is playing sound, so close other players and notifications, and use headphones if you can. No API keys, models, signing certificates or sample recordings are included.

| | macOS | Windows |
| --- | --- | --- |
| Live captions | 12 cloud services or on-device recognition, with an on-device fallback when the connection drops | xAI, reconnects when the connection drops |
| Translation and minutes | 15 services, including Ollama and LM Studio on your Mac | DeepSeek |
| Recording | Microphone and system audio on separate tracks, exported as stereo M4A | System audio and optional microphone, stereo WAV |
| Archive | Word, plain text, HTML page with playback, subtitles, Markdown | Plain text, HTML page with playback |
| Needs | Python is bundled | Electron is bundled |

Meeting languages: automatic detection, or one of the [listed languages](meeting_translate/languages.json).

## macOS

You need an Apple Silicon Mac with macOS 14.4 or later. You do not need Python, FFmpeg or the command line tools.

1. Download the file ending in `macOS-arm64.dmg` from the [latest release](https://github.com/inkharbor7665/Hearlate/releases/latest), open it, and drag Hearlate to the Applications folder.
2. Double-click Hearlate. The app is not notarized by Apple yet, so macOS says it cannot verify it. Click Done.
3. Open System Settings → Privacy & Security, scroll to the bottom, and click Open Anyway next to Hearlate. You only do this the first time.
4. The main window opens. 「开会前检查」 (Before you start) lists anything that is missing. Click 「去设置」 (Settings), enter your two API keys, and click 「保存并测试」 (Save and test). After you close the window, find the app in the menu bar as 「译」.

The 「获取密钥」 (Get a key) buttons open the provider's site. The xAI key is for speech recognition and the DeepSeek key is for translation and minutes. Both are paid services that need your own account. Keys are stored in the macOS Keychain.

**Optional local recognition.** Click 「安装」 (Install) in the settings window to download about 2 GB of speech recognition files. It needs 6 GB of free space. Captions then continue when the connection drops, and you can run meetings without an xAI key.

To update, quit the app and replace it with the new version. Your meetings, settings and keys are kept. macOS may ask you to approve the app and its recording permissions again.

To install from source, you only need the Xcode command line tools (`xcode-select --install`). This installs to `~/Applications/Hearlate.app` without administrator rights, and stops if that app already exists:

```bash
./install.sh
```

### Running a meeting

1. Click 「开始会议」 (Start meeting) in the main window, or 「译 → 开始会议…」 in the menu bar. The name and extra terms are optional. For people sitting around one Mac, set 「会议方式」 to 「线下会议」 (In person), and captions follow the microphone.
2. Check 「开会前检查」, then allow microphone and system audio recording when macOS asks. 「试音」 (Sound test) checks that both can be heard.
3. Click 「开始录音」 (Start recording). The caption window shows only the other side. Move the pointer over it for text size, compact mode, marking a key moment, scrolling back and ending.
4. Click a caption to scroll back. There you can jot a note, ask what was just said, get help with a reply, or translate what you want to say.
5. Click 「结束」 (End) and wait for processing.

Hearlate asks whether to record when a meeting app starts using the microphone. It never starts by itself. Global shortcuts for recording and marking are off until you set them in 「设置… → 通用」 (Settings → General).

Each archive has the minutes and the bilingual transcript as Word files, a plain text transcript, the recording, and an HTML page where clicking a timestamp plays that moment. In the M4A file the left channel is your microphone and the right channel is system audio. Check the recording itself for amounts, dates, commitments and who said what.

## Windows

Run the [Windows x64 installer](https://github.com/inkharbor7665/Hearlate/releases/download/v1.3.0/Hearlate-1.3.0-Windows-x64.exe) to install for your user account. Windows may show an unknown publisher warning because the installer is unsigned. Check the source and [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.3.0/SHA256SUMS.txt).

To run from source, use Node.js 22 and npm. Run the following in PowerShell from the project root.

```powershell
Set-Location windows
npm ci
npm start
```

Enter your xAI and DeepSeek keys before starting a real recording. They are stored with Electron's `safeStorage`, and the app refuses to save them if system encryption is unavailable. Meetings are saved to `Hearlate` in your Documents folder. The Windows client does not read the macOS configuration and has no local Whisper fallback.

## Providers and tools (macOS)

- **Speech recognition:** xAI, OpenAI, Deepgram, ElevenLabs, AssemblyAI, Soniox, Gemini, Alibaba Cloud Model Studio, Groq, Mistral, SiliconFlow, any OpenAI-compatible endpoint, or fully on-device with Apple's built-in recognition (macOS 26 or later) or Whisper.
- **Translation and minutes:** DeepSeek, OpenAI, Claude, Gemini, xAI, Groq, Mistral, OpenRouter, Qwen, GLM, Kimi, SiliconFlow, any OpenAI-compatible endpoint, or a local model through Ollama or LM Studio.
- **After the meeting:** see your notes and how long each person spoke, tick off action items across meetings, search, ask questions with timestamps as sources, split a long meeting into topics, change the target language, rename speakers, fix misheard words, draft a follow-up email, save a clip, and export SRT, VTT, Markdown, CSV, JSON or text.
- **Sharing:** send the minutes to a Feishu, DingTalk, WeCom or Slack group, or your own endpoint. Hearlate asks every time before sending.
- **For other AI tools:** a read-only MCP server lists, searches and reads your meetings.

These integrations follow each provider's documentation as of December 2026 and are tested against local mock servers. They have not all been checked with real accounts. Details, in Chinese: [providers](docs/services.md) and [command line and MCP](docs/command-line.md).

## Where your data goes

- On macOS, check live and post-meeting recognition separately. Audio stays local when both use on-device recognition. If you recorded with local post-meeting recognition and later switch to a cloud provider, the app asks for confirmation before processing the pending recording.
- With xAI, live recognition sends system audio and your glossary. Processing after the meeting sends speech segments from both tracks and the glossary. These services may charge you by usage.
- **Switching recognition to local Whisper does not make the app fully offline** unless you also choose Ollama or LM Studio for translation. Otherwise translation and minutes go to an online service, which can receive the transcript, context, glossary, your notes, meeting name and times. A fallback service, if you set one, receives the same content when the main one fails.
- 「遮住号码」 (Hide numbers) in 「设置… → 服务」 replaces phone numbers, email addresses, Chinese ID numbers and bank card numbers with placeholders before text goes to the translation service. Names and addresses are not hidden, and cloud recognition still hears the original audio.
- Recordings, transcripts and archives stay on your computer. Hearlate does not encrypt them.
- On macOS, if translation or minutes fail, the original recording is kept and you can process the meeting again from the menu.

## More documentation

Configuration, custom paths, troubleshooting and the source code map are in the [Chinese README](README.md). If you need something there in English, please open an issue.

To run the tests or send a change, see [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md). Questions and feedback are welcome in [Discussions](https://github.com/inkharbor7665/Hearlate/discussions). Security reports go through [SECURITY.md](SECURITY.md). Changes are listed in the [changelog](CHANGELOG.md), in Chinese.

## License

[MIT](LICENSE). Third-party components, models and cloud services have their own terms.
