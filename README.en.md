# Hearlate · AI assistant for multilingual meetings

[简体中文](README.md) · **English** · [Español](README.es.md) · [Português (BR)](README.pt-BR.md)

[![Tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml) [![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [**v1.0.9**](https://github.com/inkharbor7665/Hearlate/releases/tag/v1.0.9)

**Follow a call with bilingual captions and live minutes. Click a timestamp to hear the exact quote again.**

Hearlate captures system audio on macOS and Windows, with an optional microphone track. No bot joins the call. Recordings and meeting files stay on your computer.

**[▶ Try a negotiation](https://inkharbor7665.github.io/Hearlate/?lang=en)**　·　[macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.9/Hearlate-1.0.9-macOS-arm64.dmg)　·　[Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.9/Hearlate-1.0.9-Windows-x64.exe)

[Offline demo](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.9/Hearlate-1.0.9-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.9/SHA256SUMS.txt) · [Setup and user guide](docs/guide.en.md)

![Floating captions with a hide button at the top right](docs/caption-full.en.png)

## From the first name to the last action item

Choose a client glossary and the meeting language. Keep captions beside your call or click the eye icon to hide them while recording continues. Missed a sentence? Read the original or ask the assistant what you missed.

**Live minutes** track topics, decisions and tasks as people speak. Hearlate checks captions against the conversation and uses your glossary to correct names and technical terms.

![Mac split view with bilingual captions, live topics and tasks](docs/live.en.png)

## Does the $48,500 quote include freight?

[Open two fictional negotiations](https://inkharbor7665.github.io/Hearlate/?lang=en) and search for “freight” to compare the new quote with the original $51,000 offer. Click a timestamp to hear Elena’s words, then check who promised to send the contract on Friday. The demo needs no installation, API key or recording permissions.

[![Compare the two quotes and open the demo](docs/review.en.png)](https://inkharbor7665.github.io/Hearlate/?lang=en)

## Find an agreement across meetings

Ask “When did we discuss a 30% deposit?” and check the source meeting. Collect open tasks, draft a follow-up email or send minutes to a group chat. Both apps import audio and video and export Word documents, subtitles and Markdown.

[Mac meeting library](docs/main-window.en.png) · [Compact captions](docs/caption-compact.en.png) · [Windows Quick Connect](docs/windows-home.en.png)

## Choose your platform

| Feature | macOS | Windows |
| --- | --- | --- |
| Installation | Apple Silicon, macOS 14.4+, not notarized | x64, unsigned installer |
| Quick Connect | xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq, Mistral | xAI Grok |
| Custom setup | Choose speech and translation separately, including local speech recognition | Multiple cloud speech services, separate choice of translation and minutes provider |
| Without a key | Apple speech and translation on supported Macs with macOS 26+. Free mode skips automatic minutes | Try the demo. Real calls require a speech service |
| Two-channel audio | M4A | WAV |

Both apps start in Simplified Chinese. Choose English, Spanish or Brazilian Portuguese on the first screen. Some Windows labels remain in Chinese.

[Install on macOS](docs/guide.en.md#mac) · [Install on Windows](docs/guide.en.md#windows) · [Mac providers and data flow](docs/services.en.md)

## Data flow and privacy

**Get consent before recording.** System audio can include other apps. Test window hiding before sharing your screen. Some systems ignore it. Hearlate does not encrypt local meeting files.

Cloud speech providers receive audio. Translation providers may receive speech transcripts, glossary entries and notes. With an AI service configured, live minutes, caption refinement and term correction are on by default and may cost extra. Turn them off in Settings. Check important figures and dates against the recording.

## Resources

[Setup and user guide](docs/guide.en.md) · [CLI and MCP](docs/command-line.en.md) · [Changelog](CHANGELOG.md) · [Contributing](CONTRIBUTING.md) · [Security](SECURITY.md) · [MIT](LICENSE)
