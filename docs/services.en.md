# Choosing Speech Recognition and Translation Services

Hearlate separates two steps: **speech recognition** (turning audio into text) and **translation & minutes** (turning transcripts into translations and meeting summaries). You can pick any provider for each step, or run both locally on your Mac.

Not sure which one to choose, or what it will cost? See [Which provider to pick, and what a one-hour call costs](choose-service.en.md).

Integrations follow each provider's official documentation as of December 2026 and are tested against local mock servers. **Not every provider has been verified with a real account.** After switching providers, click Test in Settings and run a short recording to check your setup.

## Free route (no API key)

On supported Macs running macOS 26 or later, new installations start in Free mode. Switch under Settings → Services. Your previous provider settings are kept.

| Step | What is used |
| --- | --- |
| Speech recognition | Apple built-in recognition (`system`); download a speech pack for each meeting language |
| Translation | One of the three below, chosen under Settings → Services; Apple by default |
| Minutes | Not written automatically. Copy the meeting to an AI you already use |

### Three translators

| `free_translator` | What it is | Where the text goes | What you do once |
| --- | --- | --- | --- |
| `apple` (default) | Apple Translation | Stays on this Mac | Download the translation languages in Settings, or in System Settings → General → Language & Region → Translation Languages |
| `google` | The unofficial interface behind the Google Translate website | **Every sentence is sent to Google** | Nothing |
| `hymt` | Tencent's open-source Hy-MT3 1.8B (Apache-2.0), run by llama.cpp (MIT) | Stays on this Mac | Click the download button in Settings: about 1.4 GB, with 3 GB of free space needed |

The last two are used only if you choose them, and the model is downloaded only when you click the button.

- **Google Translate** publishes no terms for this kind of use and may be rate-limited or stop working at any time. To send fewer requests, a sentence is translated once it is finished; until then captions show the original.
- **Hy-MT3** is loaded during a meeting, uses about 1.6 GB of memory and quits when the meeting ends. A Mac with 8 GB may stutter. Its files are in `local-translation` in the app's data folder; delete that folder if you no longer want them.

**Accuracy: do not rely on the translation for prices or terms.** The default, Apple Translation, was tested earlier: its accuracy is average, but it is good enough for a free option. All three often get amounts, discounts and payment terms wrong. In trials with made-up sentences during development, Apple turned a five percent discount in Portuguese into the Chinese for "50% off" and *cinquenta centavos* into "50 US cents"; Google and Hy-MT3 both turned "five percent off" into "half price". Hearlate compares numbers, discounts and payment terms between each line and its translation, and shows the original next to lines that look suspicious. These checks cover English, Spanish and Portuguese wording, can raise false alarms, and miss errors. A line without a warning is not a verified line.

### Minutes

After the meeting you get the transcript and translation, and processing is then complete. The meeting's minutes page has a **Copy for an AI to write minutes** button. It puts the minutes instructions (the template you pick, the same ones the app sends to a translation service), the meeting name and time, your notes and the whole transcript with times and speakers on the clipboard. Paste it into an AI you use, such as ChatGPT, Doubao or Claude, and it writes the minutes. The first line asks for them in your translation language; the built-in instructions themselves are written in Chinese. Copying uses no network; what you paste goes to the AI you choose, under its terms. With `hide_numbers` set, phone, email, ID and card numbers are already placeholders in the copied text and can't be restored once pasted. Get participants' consent first. Very long meetings may be cut off by some AIs. From the command line: `hearlate minutes-text <meeting folder>`.

To get minutes automatically, switch to the route that uses your own key.

### What this route contacts

It doesn't use the cloud recognition, translation or minutes services you have set up, and ignores `fallback_provider`. With `google`, the sentences to translate are sent to Google; with `apple` or `hymt`, meeting content is sent to no cloud service. Features that need a language model (asking about meetings, follow-up emails, pre-meeting briefs and so on) are unavailable. There is no speaker diarization. The update check (on by default) and sending to a chat group you set up yourself are separate and still use the network.

## Your own API keys

Quick setup uses a single API key from any all-in-one provider (**OpenAI** recommended; **Alibaba Cloud Model Studio (Qwen)** and **Google Gemini** are the next choices; **xAI Grok**, **Groq** and **Mistral** also work). Paste and verify a key; the check uses silence and sample text, may incur a small charge, and saves the key only on success. To choose providers separately, customize the setup.

1. Pick a **speech recognition** provider and paste its key.
2. Pick a **translation & minutes** provider and paste its key. Minutes are written by the same provider, so there is no third key.
3. Click Test for each.

If one company serves both steps (OpenAI, Google Gemini, xAI, Groq, Mistral, Alibaba Cloud, SiliconFlow), you enter the key once. Model names live under **Advanced** and can stay empty. Ollama, LM Studio, SiliconFlow and custom endpoints have no default translation model, so Settings asks for one and uses it for captions, full transcripts and minutes. You can still choose them separately.

For example, one OpenAI key covers everything:

```json
{"live_asr": "openai", "final_asr": "openai", "chat_provider": "openai", "language": "en", "target_language": "es"}
```

Or mix providers, one key each:

```json
{"live_asr": "deepgram", "final_asr": "deepgram", "chat_provider": "anthropic", "language": "en", "target_language": "pt"}
```

## Speech recognition

| Provider | `live_asr` / `final_asr` | Live captions | Post-meeting speaker diarization | Post-meeting timestamp precision |
| --- | --- | --- | --- | --- |
| xAI Grok | `xai` | Streaming word-by-word | No | Word-level |
| OpenAI | `openai` | Streaming word-by-word | No | Segment-level |
| Deepgram | `deepgram` | Streaming word-by-word | Yes | Word-level |
| ElevenLabs Scribe | `elevenlabs` | Streaming word-by-word | Yes | Word-level |
| AssemblyAI | `assemblyai` | Streaming word-by-word | Yes | Word-level |
| Soniox | `soniox` | Streaming word-by-word | Yes | Word-level |
| Google Gemini | `gemini` | Sentence-by-sentence | Yes | Word-level |
| Alibaba Cloud Model Studio (Qwen ASR) | `qwen` | Sentence-by-sentence | No | Segment-level |
| Groq Whisper | `groq` | Sentence-by-sentence | No | Word-level |
| Mistral Voxtral | `mistral` | Sentence-by-sentence | No | Sentence-level |
| SiliconFlow SenseVoice | `siliconflow` | Sentence-by-sentence | No | Segment-level |
| Other OpenAI-compatible endpoint | `custom` | Sentence-by-sentence | No | Depends on endpoint |
| Apple built-in recognition | `system` | Streaming word-by-word | No | Word-level |
| Local Whisper | `whisper` | Streaming word-by-word | No | Sentence-level |

- Providers marked **Sentence-by-sentence** do not offer a streaming API. Hearlate detects pauses locally and uploads each utterance separately, so captions arrive slightly later without interim drafts.
- **Segment-level** means the provider does not return timestamps. Hearlate splits the recording on pauses before uploading and marks each segment with its start time.
- Speaker diarization requires enabling `diarize` and applies to the remote-audio track. In-person meetings enable diarization automatically, but still require a provider that supports it in the table above; unsupported providers label everyone generically. Speakers appear as generic numbered labels and can be renamed to real names.
- AssemblyAI live recognition bills by connection duration, including silence.
- Soniox post-meeting recognition uploads the audio file first; once results return, Hearlate requests deletion of both the uploaded file and the transcription record. For Gemini post-meeting recognition, Hearlate requests that the call not be retained.

### On-device recognition

Neither on-device option requires an API key. When both `live_asr` and `final_asr` are set to on-device options, audio never leaves your Mac. If only live recognition is set to on-device, a cloud post-meeting provider will still receive audio segments after the meeting. When a pending meeting was recorded with local post-meeting recognition, Hearlate asks for confirmation before processing it with a cloud provider. On-device recognition also acts as an automatic fallback if a cloud connection drops (preferring Whisper when both are installed).

| | Apple built-in recognition | Local Whisper |
| --- | --- | --- |
| macOS | macOS 26 or later | macOS 14.4 or later |
| Download | One speech pack per language, managed by macOS | About 2 GB |
| Languages | Chinese, English, Japanese, Korean, Portuguese, Spanish, French, German, Italian, Hindi, Cantonese | More |
| Speed (measured on M4) | ~4 seconds for 10 min of audio | ~26 seconds for 10 min of audio |

When the meeting language is set to auto-detect, Apple built-in recognition listens briefly with each installed speech pack and selects the best match. Install packs in Settings or with `hearlate speech-pack --install pt`.

When using Apple built-in recognition, if someone speaks a different language than the selected one, Hearlate re-checks the utterance against your other installed speech packs and switches if another language is clearly a better match (both live and after the meeting). Captions appear one to two seconds after the sentence finishes. Switching only works among installed packs, so install packs for every language likely to be spoken.

## Translation and minutes

Valid values for `chat_provider`: `deepseek`, `openai`, `anthropic`, `gemini`, `xai`, `groq`, `mistral`, `openrouter`, `qwen`, `zhipu`, `moonshot`, `siliconflow`, `ollama`, `lmstudio`, `custom`.

- **Ollama and LM Studio** run locally with no API key, keeping meeting text on your Mac. Pull or download a model there first, then select it in Settings.
- **custom** connects to any OpenAI-compatible API. Set `chat_base_url` and the model name yourself. Only HTTPS is accepted, except for localhost addresses.
- Minutes and Q&A use `chat_provider` and its key; there is no separate provider setting for them. You can pick three separate models: `live_model` for fast live captions, `final_model` for full-transcript translation, and `summary_model` for minutes and Q&A.
- **Fallback provider** (`fallback_provider`) steps in when the primary provider fails, so it also receives meeting text. For live captions, after 3 consecutive primary failures, Hearlate switches to the fallback for 1 minute before retrying the primary. For post-meeting translation, minutes, and Q&A, each failed request immediately retries against the fallback.

## What each service receives

| Moment | Sent to recognition service | Sent to translation service |
| --- | --- | --- |
| During a meeting | System audio, glossary | Other party's utterances, recent context lines, glossary, meeting context |
| During a meeting: live minutes (on by default) | Nothing | Other party's new utterances and translations, the live minutes so far, your notes, meeting title, glossary, meeting context. At most every 25 seconds |
| During a meeting: caption calibration and term correction (on by default) | Nothing | The latest finalized lines with translations, the two lines before them, glossary, meeting context. Sent throughout the meeting |
| Post-meeting processing | Audio segments from both tracks, glossary | Full transcript, your meeting notes, meeting title, timestamp, glossary, meeting context. If no title was set, the generated minutes are sent once more to propose a title |
| Asking about one meeting | None | That meeting's transcript, your notes, and your question |
| Cross-meeting Q&A and digests | None | Transcripts or minutes from **multiple meetings** (plus your notes for Q&A) |
| Drafting a follow-up email | None | That meeting's minutes and meeting context (or the transcript if no minutes exist) |
| Pre-meeting brief | None | Minutes from up to 10 related past meetings |
| Guessing speaker names, suggesting terms, chapter splitting | None | That meeting's transcript |
| Live meeting assistant | None | The last few minutes of the other party's speech, and what you type |

Only include background context and glossary terms that are needed for the meeting. How each provider stores or processes data is governed by its own terms. When both `live_asr` and `final_asr` use `system` or `whisper`, `chat_provider` uses Ollama or LM Studio, and no cloud `fallback_provider` is configured, no meeting data is sent to any cloud service.

### Hiding sensitive numbers

Turn on 「遮住号码」 (Hide numbers) in Settings → Services (or set `"hide_numbers": true` in `config.json`) to replace phone numbers, email addresses, Chinese national ID numbers, and bank card numbers with placeholders before sending text to a cloud translation service, then restore them when the response returns. Local models do not need redaction.

Limitations:

- Names, company names, street addresses, passport numbers, and numbers spoken across multiple sentences are still sent as-is.
- Cloud speech recognition receives raw audio and cannot redact spoken numbers. To keep audio off cloud servers too, use `system` or `whisper`.

## Related settings

These options live in `config.json` inside your data directory and can also be edited in Settings.

| Key | Description |
| --- | --- |
| `service_route` | `free` or `own_keys`. Empty preserves the previous own-key setup. |
| `stt_live_model`, `stt_model` | Models for live and post-meeting speech recognition; leave empty for defaults |
| `stt_base_url`, `chat_base_url` | Custom API endpoints (e.g., your own proxy or regional endpoint). **Your API keys and content are sent to this URL** |
| `target_language` | Translation output language (set from the interface language on first launch; `zh-Hans` if missing). Accepts `en`, `es`, `pt`, etc. |
| `diarize` | Enable post-meeting speaker diarization |
| `fallback_provider`, `fallback_model` | Backup translation provider and model |
| `summary_template`, `summary_instructions` | Minutes template ID and extra prompt instructions |
| `auto_title` | Automatically generate a meeting title from the minutes when none was entered |
| `hide_numbers` | Redact phone, email, ID, and card numbers before cloud translation (default off; see [Hiding sensitive numbers](#hiding-sensitive-numbers)) |
| `replacements` | Automatic word replacements, e.g. `{"misheard": "correct"}`, applied to both live captions and post-meeting transcripts |
| `notes_dir` | Folder where a Markdown copy of each processed meeting is also saved (for example, an Obsidian vault). Create the folder first. Files you edit, move, or delete there are left untouched |
| `exports` | Extra formats exported automatically after processing; see [Command line and AI tools](command-line.en.md) |

API keys are stored in the macOS Keychain, never in `config.json`. When launching from a terminal, you can also pass environment variables; see the `env` field in [providers.json](../meeting_translate/providers.json).

## Adding a provider

Any OpenAI-compatible service only needs a new entry in [providers.json](../meeting_translate/providers.json). Custom protocols also require post-meeting request/response handling in `meeting_translate/speech.py`, plus a new `SpeechDialect` in `LiveSpeech.swift` if streaming is supported. The helper binary for Apple built-in recognition lives in `system-speech/` and requires the macOS 26 SDK or newer to build; the one for on-device translation lives in `system-translate/`, with the same requirement. See `tests/test_providers.py` and `tests/SpeechTests.swift` for mock-server test templates.

## Sending minutes to chat groups

Create a custom webhook bot in your chat group and paste its webhook URL into Hearlate. Because the URL contains an access token, it is stored in the macOS Keychain just like API keys.

| Destination | Keychain service name | Notes |
| --- | --- | --- |
| Feishu / Lark | `hearlate-push-feishu` | If signature verification is enabled, save the signing secret under `hearlate-push-feishu-secret` |
| DingTalk | `hearlate-push-dingtalk` | If signing is enabled, save the `SEC...` secret under `hearlate-push-dingtalk-secret` |
| WeCom | `hearlate-push-wecom` | Messages longer than 4,096 bytes are split automatically |
| Slack | `hearlate-push-slack` | Uses an Incoming Webhook URL |
| Custom webhook | `hearlate-push-webhook` | Receives JSON with meeting title, time, duration, language, minutes, and action items |

If a bot uses keyword-based security, add `会议纪要` as a keyword. **Only the minutes and action items are sent—never the full transcript or audio.**
