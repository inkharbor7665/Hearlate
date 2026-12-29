# Hearlate

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

[简体中文](README.md) · **English** · [Español](README.es.md) · [Português (BR)](README.pt-BR.md)

Hearlate displays live translated captions for meetings playing on your computer and turns each call into a timestamped bilingual transcript, minutes, and interactive review page afterwards. It is built first for people who want to follow foreign-language meetings in Chinese, and also comes in English, Spanish, and Portuguese. Both the macOS menu bar app and the standalone [Windows client](windows/) record system audio directly, so no bot joins the call.

**Download 1.0.8** · [Interactive demo](https://inkharbor7665.github.io/Hearlate/?lang=en) · [macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-macOS-arm64.dmg) · [Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe) · [Offline demo ZIP](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt)

> **App interface note:** The Mac app starts in Simplified Chinese and translates into Chinese. On first launch, pick **English**, **Español**, or **Português (BR)** at the top of the main window; the translation language changes with it. Later, change it under **Settings → General** (「设置 → 通用」 in the Chinese interface), where you can also follow the system language. If you upgrade from an earlier version, your languages stay as they were. The Windows app interface is available in Chinese only.

## Try a negotiation in one minute

Open the **[interactive browser demo](https://inkharbor7665.github.io/Hearlate/?lang=en)** (supports English, Spanish, Portuguese, and Simplified Chinese interfaces, with English, Spanish, or Portuguese as the spoken meeting language), click **Try a sample meeting** inside the app, or unzip the offline demo and open `index.html` (it opens in Chinese; choose your language at the top right). No installation, API key, microphone, or recording permission is needed. The dialogue is fictional, and minutes and action items are extracted locally by deterministic rules. Playback uses an installed local system voice when available and timed captions otherwise. Everything resets when closed.

1. Click **Play demo** to hear Elena state whether the USD 48,500.00 quote includes freight. Click any timestamp to replay from that line, or switch the spoken language in the player bar.
2. Search for `freight` across both meetings to compare against the initial USD 51,000.00 quote. Clear the search and check **Payment terms** and **Delivery & Tasks**.
3. Open **Tasks** to verify who committed to sending the contract and confirming freight, then check off completed items.

![Side-by-side business review of two fictional meetings](docs/review.en.png)

### Reviewing your own meetings

Open **Business Review** to inspect a processed meeting or compare it side by side with an earlier call. Filter by prices & quantities, payment terms, or delivery & commitments, and toggle **Flagged only** to spot potential number, currency, unit, or date mismatches. Valid timestamps in the minutes jump straight to that moment in the recording. All checks run locally via deterministic rules and may miss edge cases—always verify against the original audio.

Before a call, you can select a customer glossary: manage glossaries under **Settings → Glossaries** on macOS, or save terms with 「另存词库」 on Windows. When using cloud services, selected terms may be sent to your provider. Task checkboxes for real meetings persist locally (in `跟进.json` inside each meeting folder on Windows).

## Live captions and meeting library

![Caption window showing earlier lines, the current translation, and the original text](docs/caption-full.en.png)

Compact mode shows only the current translation.

![Compact caption window](docs/caption-compact.en.png)

The main window lists every meeting. Click any green timestamp to play the recording from that moment.

![Main window with meeting list, minutes, speaker talk time, and playback bar](docs/main-window.en.png)

**Get consent from participants before recording.** System audio captures sound from every app on your computer. Close unrelated media players and notifications, and use headphones when possible. Hearlate does not bundle API keys, AI models, signing certificates, or sample recordings.

| Feature | macOS | Windows |
| --- | --- | --- |
| Live captions | 12 cloud services or on-device recognition; reconnects on drop and falls back to on-device if installed | xAI only; reconnects on drop |
| Translation & minutes | 15 services, including local Ollama and LM Studio | xAI Grok or DeepSeek |
| Recording | Separate mic and system tracks, exported as stereo M4A | System audio and optional mic, stereo WAV |
| Archive formats | Word (`.docx`), plain text, interactive HTML playback, subtitles, Markdown | Plain text, interactive HTML playback |
| Runtime | Python is bundled inside the app | Electron is bundled in the installer |

Meeting languages: automatic detection, or any language listed in [languages.json](meeting_translate/languages.json).

## Install on macOS

Requires an Apple Silicon Mac running macOS 14.4 or later. No Python, FFmpeg, or command-line tools required.

1. Download the `macOS-arm64.dmg` file from the [latest release](https://github.com/inkharbor7665/Hearlate/releases/latest), open it, and drag Hearlate into **Applications**.
2. Double-click Hearlate. Because the app is not yet notarized by Apple, macOS will report that it cannot verify the developer—click **Done**.
3. Open **System Settings → Privacy & Security**, scroll to the bottom, and click **Open Anyway** next to Hearlate. You only need to do this once.
4. Check permissions in the main window. On supported Macs, choose Free to download language packs or use your own API key. Reopen the window from the menu bar.

### Choosing speech recognition and translation services

Hearlate separates **speech recognition** (audio to text) from **translation & minutes** (text to translated captions and summaries). On macOS, you can pick any supported cloud provider for each step, or run both locally on your Mac with Apple's built-in recognition / local Whisper and Ollama / LM Studio. See [Choosing Speech Recognition and Translation Services](docs/services.en.md) for a full comparison.

**Free** is selected on supported new installations running macOS 26 or later. Download language packs for Apple speech recognition and translation. You can copy the transcript to an AI for minutes. Optional translators include on-device Hy-MT and Google, which receives your text.

**Your own API key** is the default on earlier macOS versions. In Quick setup, pick an all-in-one provider (**xAI Grok** or **OpenAI** recommended, or **Google Gemini**, **Alibaba Cloud Model Studio (Qwen)**, **Groq**, or **Mistral**), then paste and verify one key for recognition, translation and automatic minutes. The chosen provider receives audio and text and charges by usage. You can also mix providers in Customize services. The following table applies to this mode.

| Role | What it does | If not configured |
| --- | --- | --- |
| Speech recognition (cloud or on-device) | Turns meeting audio into text | Cannot start a meeting unless an on-device engine is selected |
| Translation & minutes (cloud or local model) | Translates captions and writes minutes | Shows original transcript only; post-meeting processing waits until configured |

Cloud providers require your own account and bill by usage; the **Get key** button in Settings opens each provider's key page. API keys are stored in the macOS Keychain and never written to configuration files or logs.

### On-device recognition (optional)

When both live and post-meeting recognition are set to on-device options, audio never leaves your Mac. Translation and minutes still use an online service unless you also switch translation to **Ollama** or **LM Studio**.

- **Apple built-in recognition** — requires macOS 26 or later. Download the language packs you need in **Settings → Services**.
- **Local Whisper** — click **Install** on the same page to download ~2 GB of runtime components and model weights (requires 6 GB of free disk space).

Once ready, on-device recognition automatically takes over for live captions if your internet connection drops.

### Updating and uninstalling

- **Update:** Hearlate checks once a day and shows a notice in the main window and menu when a new version is out. It never downloads or installs anything itself. To update, quit Hearlate and replace the old copy in Applications with the new version. Meetings, settings, and Keychain keys are preserved. macOS may ask you to approve the app and re-grant recording permissions.
- **Uninstall:** Remove your API keys in Settings first, then drag Hearlate to the Trash. Meetings and settings live in `~/Library/Application Support/Hearlate`; delete that folder if you no longer need it.

### Installing from source

Only the Xcode Command Line Tools are required. If you have not installed them yet, run `xcode-select --install`, then from the repository root run:

```bash
./install.sh
```

The script downloads a pinned Python build into the app bundle and installs to `~/Applications/Hearlate.app` without `sudo`. It stops without overwriting if the destination already exists. Pass `--with-local` to install local Whisper recognition at the same time.

## Using Hearlate on macOS

### During a meeting

1. Click **Start Meeting** in the main window, or **Start Meeting…** from the menu bar icon. Meeting title and extra terms are optional. For people gathered around one Mac, set **Meeting mode** to **In person** so captions follow the microphone.
2. Check **Pre-meeting check**. On first use, grant microphone and system audio recording permissions when macOS prompts, and optionally run **Sound Test**.
3. Click **Start Recording**. The caption window shows only the other side's speech. Hover over it to reveal controls for font size, compact mode, marking a key moment, scrolling back, and ending the call.
4. Click captions to scroll back. From the drawer below, you can jot a note, ask what was just said, get help replying, or translate what you want to say into the other party's language.
5. If the wrong language is selected and no text appears, the caption window alerts you. You can switch the meeting language mid-call via **Meeting language** in the menu bar icon and re-transcribe the unrecognized last minute.
6. Click **End** and wait for background processing. When finished, open the meeting from the caption window or menu bar.

When Zoom, Teams, or other meeting apps start using your microphone, Hearlate asks whether you want to record—it never starts automatically. Turn this prompt off in **Settings → General**. Global hotkeys for starting/stopping recording and marking moments are also available there (unset by default).

### After the meeting

- **Missing audio** — The Mac app lists interruptions by track. Choose an interval to play from two seconds before it. A gap marks audio that was unavailable or could not be saved. Resuming recording does not recover it.
- **Read and listen:** Minutes highlight numbers, amounts, and dates. Your notes, bookmarks, and speaker talk times appear on the same page. Split long calls into topic chapters to jump by section.
- **Action items:** Open tasks across all meetings appear in one checklist. Check them off or send them to Apple Reminders.
- **Search and Q&A:** Search across all meetings or ask questions about one meeting or your whole archive, with timestamped citations. Check **Pre-meeting brief** before a follow-up call.
- **Edit:** Rename meetings and speakers, fix misheard words, rewrite minutes with another template, re-translate into another language, re-transcribe from the saved audio, or add terms to your glossary.
- **Export and share:** Export to 6 formats (SRT, VTT, Markdown, CSV, JSON, plain text), draft a follow-up email, or push minutes to Feishu, DingTalk, WeCom, Slack, or a custom webhook (always with a confirmation prompt). Right-click any paragraph in the transcript to save that audio clip.
- **Import:** Process existing audio or video recordings (multiple files or entire folders; source files are read-only).
- **Cleanup:** View audio storage usage in **Settings → General** and move old recordings to the Trash while keeping transcripts and minutes.

Each meeting is archived as a folder containing `Playback.html`, `Minutes.docx`, `Transcript (original and translation).docx`, `Transcript.txt`, and `Recording.m4a`. File names follow the interface language when the meeting is first processed and stay the same afterward; older meetings keep their Chinese file names. Keep the recording and HTML playback file together if you move the folder. In the stereo M4A file, the left channel is your microphone and the right channel is system audio.

**Minutes are generated by AI and may contain recognition or interpretation errors.** Timestamp tags are checked only to confirm they point to an existing speech segment. Always verify amounts, dates, commitments, and speaker attribution against the recording.

All post-meeting workflows are also available from the command line, alongside a read-only MCP server for AI tools like Claude Desktop. See [Command Line and AI Tools (MCP)](docs/command-line.en.md).

## Data flow and privacy

- With cloud speech recognition, live captions send system audio and your glossary; post-meeting processing sends speech segments from both tracks and your glossary. Providers may bill by usage.
- **Switching speech recognition to on-device still sends text to an online translation service** unless you also pick Ollama or LM Studio (with no cloud fallback provider). Translation services receive utterances, recent context, and your glossary; minutes also receive the meeting title, timestamp, full transcript, and your notes. If a fallback provider is configured, it receives the same data when the primary provider fails. See [What each service receives](docs/services.en.md#what-each-service-receives).
- With a translation service set up, **live minutes, caption calibration and term correction are on by default**. During a meeting they keep sending utterances, translations and your glossary to that service; live minutes also send your notes and the meeting title. This adds usage and cost. Turn them off under **Settings → General** and **Settings → Captions**. The free route never calls an online service for them.
- **Hide windows during screen sharing** is only a request to the system. Newer macOS versions and some meeting apps ignore it, so others may still see the windows. For important calls, share a single window.
- Enabling **Hide numbers** under **Settings → Services** replaces phone numbers, email addresses, Chinese ID numbers, and bank card numbers with placeholders before sending text to cloud translation. Names and street addresses are not masked, and cloud speech recognition still hears the raw audio.
- Sending tasks to Apple Reminders only adds new reminders; it never edits or deletes existing ones.
- Calendar integration is off by default. When enabled, it is read-only; attendee names are added to the recognition vocabulary.
- The daily update check asks GitHub for the latest version number. It sends no meeting content or settings; GitHub sees your IP address, as with any website. Turn it off under **Settings → General**.
- Pushing to chat groups sends only minutes and action items, always requiring manual confirmation. Webhook URLs are stored in the macOS Keychain.
- Recordings, transcripts, status files, and archives stay local and are not encrypted by Hearlate. Choosing a cloud-synced folder subjects files to that service's sync rules.
- Post-meeting processing verifies track counts and duration. Only after everything succeeds are app-managed temporary recordings moved to the Trash (or kept if `keep_raw` is enabled). If translation or minutes fail, raw recordings and partial results are preserved so you can retry from the menu once back online.

## macOS configuration

The default data directory is `~/Library/Application Support/Hearlate`. Most options can be changed in Settings or by editing `config.json` inside the data directory and restarting Hearlate. Full defaults live in [defaults.json](meeting_translate/defaults.json), shared by Swift and Python. Invalid configuration prevents starting a meeting so you do not accidentally use an unintended recognition mode.

| Key | Description |
| --- | --- |
| `language`, `target_language` | Spoken meeting language (`auto` or a code from [languages.json](meeting_translate/languages.json)) and translation target language (`zh-Hans` on a new install; changes with the interface language you pick on first launch) |
| `live_asr`, `final_asr` | Live and post-meeting speech recognition provider (default `xai`). See [Choosing Services](docs/services.en.md) |
| `chat_provider` | Translation and minutes provider; empty defaults to DeepSeek |
| `live_model`, `final_model`, `summary_model` | Models for live captions, full-transcript translation, and minutes; empty uses defaults |
| `chat_base_url`, `stt_base_url` | Custom endpoints (HTTPS only, except localhost). Keys and content are sent to these URLs |
| `keychain_service`, `chat_key_service` | Custom macOS Keychain service names (names only; normally left empty) |
| `meeting_context`, `vocabulary` | Optional meeting context and comma-separated general vocabulary |
| `customer_glossaries` | Map of glossary names to comma-separated terms; match automatically, pick manually, or use general terms only |
| `detect_meetings` | Ask whether to record when a meeting app activates the microphone |
| `check_updates` | Check GitHub once a day for a new version and show a notice (on by default) |
| `record_hotkey`, `mark_hotkey` | Global hotkeys for start/stop recording and marking key moments (e.g. `control+option+M`); empty disables |
| `use_calendar` | Pre-fill meeting title and attendees from macOS Calendar (off by default) |
| `caption_size`, `caption_opacity` | Caption font size and background opacity |
| `caption_original`, `caption_highlight`, `compact` | Show original text, highlight numbers/dates, compact mode |
| `echo_reduction`, `diarize` | Post-meeting echo suppression (recognition copy only) and speaker diarization |
| `whisper_model`, `model_cache` | Local Whisper model ID or absolute directory path, and model cache directory |
| `python` | Empty uses the bundled Python. Custom interpreters must have [requirements.txt](requirements.txt) and [requirements-local.txt](requirements-local.txt) installed |
| `output_dir`, `trash_dir`, `keep_raw` | Archive folder, Trash folder, and switch to preserve raw temporary recordings |

For fallback providers, summary templates, automatic word replacements, Markdown notes sync, and auto-exports, see [Related settings](docs/services.en.md#related-settings).

Directory settings accept absolute paths and `~/`; relative paths resolve from the data directory. Glossary terms merge in priority order (session terms → selected glossary → general vocabulary), deduplicated up to 100 terms (max 50 characters each). Example `config.json`:

```json
{
  "language": "en",
  "target_language": "es",
  "output_dir": "~/Documents/MeetingNotes",
  "vocabulary": "Milestone, Review",
  "customer_glossaries": {"Weekly Sync": "Sprint, Roadmap"},
  "keep_raw": true
}
```

### Custom paths and environment variables

| Variable | Purpose |
| --- | --- |
| `MEETING_INSTALL_DIR` | Installation directory for `install.sh` (default `~/Applications`) |
| `MEETING_HOME` | Custom data directory; pass the same absolute path when installing and launching |
| `MEETING_OUTPUT_DIR`, `MEETING_LOG_DIR` | Runtime overrides for archive and log directories (defaults: `Archives` and `Logs` inside data dir) |
| `MEETING_KEEP_RAW=1` | Keep temporary recordings for the current run |
| `XAI_API_KEY`, `DEEPSEEK_API_KEY` (and other provider `env` keys) | Supply API keys when launching from a terminal (takes precedence over Keychain; ignored when opened from Finder) |
| `MEETING_KEYCHAIN` | Alternate Keychain file path for development and testing |
| `MEETING_SIGN_ID` | Optional local code-signing identity during build (defaults to ad-hoc signing, which may re-prompt for permissions after rebuilds) |
| `MEETING_BUILD_CACHE` | Cache directory for downloaded Python runtime during build (default `~/Library/Caches/Hearlate-build`) |

If you already have an MLX Whisper model on disk, set `whisper_model` to its absolute directory path before installing local recognition to skip re-downloading.

### Troubleshooting

- **App cannot be opened / unverified developer:** Follow step 3 of [Install on macOS](#install-on-macos). If "Open Anyway" does not appear, double-click Hearlate once and check Privacy & Security again.
- **No captions appear:** Open **Pre-meeting check** in the Start Meeting view, run **Sound Test** to verify system audio is audible, and check the meeting language. After changing providers, click **Test** in **Settings → Services**.
- **Warning that audio is not being saved:** The disk is full or cannot be written to. Recording resumes automatically once you free up space; the part that was not saved stays silent and cannot be recovered.
- **Warning that the microphone is not connected:** Hearlate reconnects automatically. If it keeps failing, choose another microphone in **System Settings → Sound → Input**.
- **Local recognition fails to install:** Check your internet connection and free disk space, then click **Install** again (partially downloaded files are reused). See `Logs/local-install.log` for error details.
- **Post-meeting processing fails:** Inspect `Logs/finalize.log`, `status/`, and `录制中/` inside the data directory without deleting the recording. Explicit empty responses from cloud STT stay blank; timeouts or missing word timings retry and fall back to local recognition if installed. Network or key errors pause processing so retrying only fills unfinished segments.
- **Error codes:** Post-meeting errors are logged in `Logs/finalize.log`; live session errors are logged in `Logs/app.log`. Logs record only error types and status codes, never response bodies.
- **Re-processing a single meeting from the terminal:** Normally use **Retry Unfinished Meetings** from the menu bar. To run manually on a folder containing `meta.json` and at least one raw WAV track:

```bash
RES="/Applications/Hearlate.app/Contents/Resources"
DATA="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
MEETING_KEEP_RAW=1 "$RES/python/bin/python3.12" -IB "$RES/py/finalize.py" "$DATA/录制中/<meeting-folder>"
```

| Log entry | Common cause |
| --- | --- |
| `MissingKeyError` | Required API key is missing from Keychain |
| `HTTP 400` | Invalid API key (e.g. xAI), invalid model name, or bad request parameters |
| `HTTP 401` | Invalid API key (e.g. DeepSeek or other provider) |
| `HTTP 402` | Insufficient account balance |
| `HTTP 403` | Account lacks permission for the requested model or endpoint |
| `HTTP 429` | Rate limit reached or quota exhausted |
| `HTTP 5xx` | Provider server error; retry processing later |
| `URLError`, `TimeoutError`, `NSURLErrorDomain` | Network unreachable or timed out (if accompanied by an HTTP code, follow the HTTP code) |

## Windows

<img src="docs/windows-home.png" width="420" alt="Windows client main screen (Chinese interface)">

Download and run the [Windows x64 installer](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe). It installs to your user directory and bundles Electron, so Node.js is not needed. Because the installer is unsigned, Windows may display an unknown publisher prompt—verify the download source and [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt).

To run from source, you need Node.js 22 and npm. From the project root in PowerShell:

```powershell
Set-Location windows
npm ci
npm start
```

Windows uses one **xAI Grok** key for recognition, translation and minutes. You can still use **DeepSeek** for translation and minutes. Keys are stored with Electron's `safeStorage`, and the app refuses to save them if system encryption is unavailable; change or remove them under 「管理密钥」 (Manage keys). Recording requires a working playback device; a microphone is optional. Windows may show a screen-sharing indicator while capturing audio, though only audio is saved.

Application data defaults to `%APPDATA%\Hearlate`, and meeting archives are saved to `Hearlate` in your Documents folder (override with absolute paths via `MEETING_HOME` and `MEETING_OUTPUT_DIR`). The Windows client is a standalone codebase—it does not read macOS `config.json` and has no local Whisper fallback.

## Development and testing

Bug reports, documentation improvements, and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) and [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md), or join [Discussions](https://github.com/inkharbor7665/Hearlate/discussions). Report security issues privately via [SECURITY.md](SECURITY.md). Release notes are kept in [CHANGELOG.md](CHANGELOG.md) (in Chinese).

- `./build.sh` or `./build.sh --dry` compiles, signs, and verifies a temporary app bundle and prints its path without installing or launching. Pass `--with-runtime` to bundle Python.
- `bash tests/run.sh` runs offline Swift and Python tests in a macOS desktop session (requires only Xcode Command Line Tools; downloads the release Python runtime if no Python with NumPy is available). Tests use a temporary data dir, temporary Keychain, synthetic audio, and local mock servers.
- `./package.sh` builds the macOS DMG into `dist/`.
- Pushing a `v*` tag triggers automated builds for the macOS DMG, Windows installer, offline demo ZIP, and `SHA256SUMS.txt` as a draft release.
- `bash tests/preview.sh` renders fictional UI previews to a temporary folder (used to generate the macOS screenshots in `docs/`). It renders the Chinese interface by default; pass `en`, `es`, or `pt-BR` for another one. The English screenshots end in `.en.png`.
- In `windows/`, run `npm ci` then `npm test` (UI tests require Google Chrome; Electron tests require a desktop session). Run `npm run dist` to package the Windows installer.
- If Ruff is installed, run `ruff check .` and `ruff format --check .`.

| Source | Responsibility |
| --- | --- |
| `MeetingTranslate.swift`, `Configuration.swift` | Startup, audio capture, meeting lifecycle, configuration |
| `windows/review/` | Shared offline demo and business review page (macOS, Windows, GitHub Pages) |
| `UI/` | macOS SwiftUI views (captions, main window, settings, menu bar); shared styles in `Theme.swift` |
| `Services.swift`, `Settings.swift` | Provider catalog, Keychain storage, optional local recognition installer |
| `LiveSpeech.swift`, `LiveWorker.swift`, `LiveRouting.swift`, `LiveTranslate.swift` | Cloud streaming & local live STT, reconnect recovery, live translation |
| `Privacy.swift` | Sensitive-number redaction before cloud translation |
| `Updates.swift` | Daily check for a new version |
| `Sentences.swift`, `Glossary.swift`, `MeetingNotes.swift` | Sentence splitting, glossary merging, notes and bookmarks |
| `CaptionWatch.swift`, `RecordingWatch.swift`, `AudioClip.swift` | Detecting silence or language mismatch, unsaved audio, or a disconnected microphone; audio clip export |
| `MeetingDetector.swift`, `MeetingCalendar.swift`, `TodoReminders.swift`, `HotKey.swift` | Meeting app detection, Calendar reader, Reminders export, global hotkeys |
| `system-speech/` | Helper binary for Apple built-in speech recognition |
| `runtime.sh`, `package.sh`, `install_local.py` | Bundled Python setup, DMG packaging, local Whisper installer |
| `hearlate.py`, `live_worker.py`, `finalize.py` | Python CLI entry points invoked by Swift |
| `meeting_translate/config.py`, `defaults.json`, `providers.json` | Path resolution, shared defaults, config validation, provider definitions |
| `audio.py`, `speech.py`, `cloud.py`, `local.py`, `system.py`, `live.py` | Audio segmentation, cloud/Whisper/Apple STT, live worker |
| `transcription.py`, `quality.py`, `translation.py` | Segment retry, deduplication & verification, translation & minutes |
| `pipeline.py`, `archive.py`, `playback.py`, `exports.py` | Post-meeting pipeline, state recovery, archiving, multi-format export |
| `library.py`, `assistant.py`, `todos.py`, `notes.py`, `push.py`, `mcp.py` | Archive search, Q&A and drafting, todos, notes, chat push, MCP server |
| `windows/` | Standalone Electron client and test suite |

## License

Source code is licensed under the [MIT License](LICENSE). Third-party components, models, and cloud services are subject to their respective terms.
