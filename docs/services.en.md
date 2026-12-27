# Choosing Speech Recognition and Translation Services

Hearlate separates two steps: **speech recognition** (turning audio into text) and **translation & minutes** (turning transcripts into translations and meeting summaries). You can pick any provider for each step, or run both locally on your Mac.

Integrations follow each provider's official documentation as of December 2026 and are tested against local mock servers. **Not every provider has been verified with a real account.** After switching providers, click Test in Settings and run a short recording to check your setup.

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
- You can pick three separate models: `live_model` for fast live captions, `final_model` for full-transcript translation, and `summary_model` for minutes and Q&A.
- **Fallback provider** (`fallback_provider`) steps in when the primary provider fails, so it also receives meeting text. For live captions, after 3 consecutive primary failures, Hearlate switches to the fallback for 1 minute before retrying the primary. For post-meeting translation, minutes, and Q&A, each failed request immediately retries against the fallback.

## What each service receives

| Moment | Sent to recognition service | Sent to translation service |
| --- | --- | --- |
| During a meeting | System audio, glossary | Other party's utterances, recent context lines, glossary, meeting context |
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

Any OpenAI-compatible service only needs a new entry in [providers.json](../meeting_translate/providers.json). Custom protocols also require post-meeting request/response handling in `meeting_translate/speech.py`, plus a new `SpeechDialect` in `LiveSpeech.swift` if streaming is supported. The helper binary for Apple built-in recognition lives in `system-speech/` and requires the macOS 26 SDK or newer to build. See `tests/test_providers.py` and `tests/SpeechTests.swift` for mock-server test templates.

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
