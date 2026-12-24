# Hearlate

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.md) · **English**

Hearlate shows live Simplified Chinese captions for whatever your computer is playing, and turns the meeting into a bilingual transcript and Chinese minutes afterwards. It is built for Chinese speakers who sit in meetings held in English, Portuguese or Spanish.

There is a macOS menu bar app and a separate [Windows client](windows/). Both record system audio directly, so no bot joins the call.

![Caption window with the previous line, the current translation and the original text](docs/caption-full.png)

> **The interface is in Chinese.** On macOS you can translate into other languages, not only Simplified Chinese. This page gives the Chinese label next to each English description.

**Get consent from the participants before you record.** System audio includes every app that is playing sound, so close other players and notifications, and use headphones if you can. No API keys, models, signing certificates or sample recordings are included.

| | macOS | Windows |
| --- | --- | --- |
| Live captions | xAI, with a local MLX Whisper fallback when the connection drops | xAI, reconnects when the connection drops |
| Translation and minutes | DeepSeek by default, or a compatible endpoint | DeepSeek |
| Recording | Microphone and system audio on separate tracks, exported as stereo M4A | System audio and optional microphone, stereo WAV |
| Archive | Word, plain text, HTML page with playback | Plain text, HTML page with playback |
| Built with | Swift, Python, FFmpeg | Node.js, Electron |

Meeting languages: automatic detection, English, Portuguese, Spanish and Chinese.

## macOS

You need an Apple Silicon Mac. The build target is macOS 14.4 or later, though dependencies such as MLX may need a newer system. There is no prebuilt download yet, so installing means building from source, with a few GB of free space for the speech model.

```bash
xcode-select --install
brew install python@3.12 ffmpeg
```

```bash
PYTHON_BIN="$(brew --prefix python@3.12)/bin/python3.12" ./install.sh
```

The script creates its own virtual environment, downloads the default Whisper model, and installs to `~/Applications/Hearlate.app`. It does not need administrator rights. It stops if that app already exists. To update, quit and move the old app away first, and keep your data folder.

Store your own API keys in the macOS Keychain. Each command prompts for the key. Keep the trailing `-w` so that the key stays out of your shell history.

```bash
security add-generic-password -U -s hearlate-xai -a "$USER" -w
```

```bash
security add-generic-password -U -s hearlate-chat -a "$USER" -w
```

The first key is for xAI speech recognition. To use only local recognition, skip it and set both `live_asr` and `final_asr` to `whisper`. The second key is for DeepSeek translation and minutes.

### Running a meeting

1. Open the app and click 「译」 in the menu bar. Allow microphone and system audio recording when macOS asks.
2. Pick the meeting language under 「会议语言」. You can keep a glossary per customer under 「客户词库」.
3. Click 「开始会议…」 (Start meeting) and enter an optional name and extra terms. The floating window shows only the system audio side. Click a caption to scroll back through the meeting.
4. Click 「结束会议」 (End meeting) and wait for processing. 「打开会议记录文件夹」 opens the archive folder.

Each archive has the Chinese minutes and the bilingual transcript as Word files, a plain text transcript, the recording, and an HTML page where clicking a timestamp plays that moment. In the M4A file the left channel is your microphone and the right channel is system audio. Check the recording itself for amounts, dates, commitments and who said what.

## Windows

You need Node.js 22 and npm. In PowerShell, from the project root:

```powershell
Set-Location windows
npm ci
npm start
```

Enter your xAI and DeepSeek keys in the app. They are stored with Electron's `safeStorage`, and the app refuses to save them if system encryption is unavailable. Meetings are saved to `Hearlate` in your Documents folder. The Windows client does not read the macOS configuration and has no local Whisper fallback.

## Providers and tools (macOS)

- **Speech recognition:** xAI, OpenAI, Deepgram, ElevenLabs, AssemblyAI, Soniox, Gemini, Alibaba Cloud Model Studio, Groq, Mistral, SiliconFlow, any OpenAI-compatible endpoint, or fully on-device with Apple's built-in recognition (macOS 26 or later) or Whisper.
- **Translation and minutes:** DeepSeek, OpenAI, Claude, Gemini, xAI, Groq, Mistral, OpenRouter, Qwen, GLM, Kimi, SiliconFlow, any OpenAI-compatible endpoint, or a local model through Ollama or LM Studio.
- **After the meeting:** import recordings, search, ask questions across meetings with timestamps as sources, change the target language, rename speakers, fix misheard words, and export SRT, VTT, Markdown, CSV, JSON or text.
- **For other AI tools:** a read-only MCP server lists, searches and reads your meetings.

These integrations follow each provider's documentation as of December 2026 and are tested against local mock servers. They have not all been checked with real accounts. Details, in Chinese: [providers](docs/services.md) and [command line and MCP](docs/command-line.md).

## Where your data goes

- With xAI, live recognition sends system audio and your glossary. Processing after the meeting sends speech segments from both tracks and the glossary. These services may charge you by usage.
- **Switching recognition to local Whisper does not make the app fully offline** unless you also choose Ollama or LM Studio for translation. Otherwise translation and minutes go to an online service, which can receive the transcript, context, glossary, meeting name and times.
- Recordings, transcripts and archives stay on your computer. Hearlate does not encrypt them.
- On macOS, if translation or minutes fail, the original recording is kept and you can process the meeting again from the menu.

## More documentation

Configuration, custom paths, offline installation, troubleshooting and the source code map are in the [Chinese README](README.md). If you need something there in English, please open an issue.

To run the tests or send a change, see [CONTRIBUTING.md](CONTRIBUTING.md). Security reports go through [SECURITY.md](SECURITY.md). Changes are listed in the [changelog](CHANGELOG.md), in Chinese.

## License

[MIT](LICENSE). Third-party components, models and cloud services have their own terms.
