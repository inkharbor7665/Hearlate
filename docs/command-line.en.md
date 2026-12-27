# Command Line and AI Tools (MCP)

Every post-meeting workflow available in the macOS app can also be run from the command line. First define a helper function in your terminal:

```bash
APP="/Applications/Hearlate.app/Contents/Resources"
hearlate() { "$APP/python/bin/python3.12" -IB "$APP/py/hearlate.py" "$@"; }
```

Each line of output is a JSON object: `progress` updates while running, followed by a final `result` or `error` line. Pass the full path for `<meeting-folder>` (use `hearlate list` to find it).

## Common commands

| Command | Description |
| --- | --- |
| `hearlate list` | List all archived meetings |
| `hearlate search "quote delivery"` | Search across all meetings (all terms must match) |
| `hearlate import recording.mp3 --name Weekly --language en` | Process existing audio or video files (read-only on source files). Accepts multiple files or folders; previously imported files are skipped |
| `hearlate export <meeting-folder> --format srt --text target` | Export a meeting. Formats: `srt`, `vtt`, `md`, `csv`, `json`, `txt`. Text mode: `both` (bilingual), `source`, or `target` |
| `hearlate summarize <meeting-folder> --template sales` | Regenerate minutes with a different template. Run `hearlate templates` to list all templates |
| `hearlate translate <meeting-folder> --target en` | Translate into a different target language or fill in missing translations |
| `hearlate rename <meeting-folder> --name "New title" --speakers '{"对方 1":"Alex"}'` | Rename a meeting and its speakers |
| `hearlate correct <meeting-folder> wrong right --remember` | Fix a misheard word. Add `--remember` to apply it automatically to future meetings |
| `hearlate redo <meeting-folder> --language pt` | Re-transcribe from the archived recording (for example after changing providers or language) |
| `hearlate ask <meeting-folder> "Was the delivery date confirmed?"` | Ask a question about one meeting |
| `hearlate ask-all "What was the previous quote?" --days 30` | Search for answers across meetings, citing which meeting and timestamp |
| `hearlate digest --days 7` | Combine recent meetings into a single digest |
| `hearlate todos` | List open action items across meetings (`--days 7` for recent days, `--all` to include completed items) |
| `hearlate todo-done <meeting-folder> <id>…` | Mark action items complete (`--undo` to reopen). Regenerating minutes resets checkmarks |
| `hearlate draft <meeting-folder>` | Draft a follow-up email in the counterpart's language with a translation for review. Use `--kind update` for an internal status update. Drafts only—never sends |
| `hearlate prepare "Alex"` | Pre-meeting brief: summarize past meetings with a person or topic and open commitments |
| `hearlate chapters <meeting-folder>` | Split a meeting into topic chapters and save the table of contents |
| `hearlate storage` | Show how much disk space each meeting's recording uses |
| `hearlate drop-audio <meeting-folder>…` | Move recordings to the Trash while keeping transcripts, translations, and minutes (`--older-than 90` cleans all meetings older than 90 days) |
| `hearlate suggest-terms <meeting-folder>` | Suggest domain terms from the meeting to add to your glossary (suggestions only, not saved automatically) |
| `hearlate guess-names <meeting-folder>` | Guess who each generic speaker label is based on introductions, with supporting quotes (suggestions only) |
| `hearlate push <meeting-folder> --to slack` | Send minutes to a chat group (`feishu`, `dingtalk`, `wecom`, `slack`) or your own `webhook` |
| `hearlate push-targets` | List available push destinations and whether their webhook URL is configured |
| `hearlate speech-pack` | List languages supported by Apple built-in recognition. Add `--install pt` to download a pack |

Single-language exports keep only the chosen language and mark missing translations with a pending placeholder (`〔翻译待补〕`). Single-language JSON includes only paragraphs, start/end times, speakers, and the selected text. Bilingual JSON includes the full record and personal notes—review before sharing. Titles, speaker names, and transcript text itself may still contain private information.

If `redo` does not complete, the existing transcript is left untouched. Once complete, the previous version is backed up in the same folder and the recording is not re-encoded.

`ask-all`, `digest`, and `prepare` send content from multiple meetings to your configured translation provider. When text exceeds the size limit, Q&A keeps the most relevant excerpts and digests drop the oldest meetings first (reported as `skipped` in the result).

### Custom minutes templates

Place a `templates.json` file in your data directory matching the schema of the built-in [templates.json](../meeting_translate/templates.json). Any template with the same ID overrides the built-in one.

## Connecting AI tools via MCP

Hearlate includes a local read-only MCP server so tools like Claude Desktop or ChatGPT Desktop can list, search, and read your meeting archive. The server itself makes no network requests, **but any meeting text the AI tool reads will be sent to that tool's underlying model.**

For tools configured with JSON, add:

```json
{
  "mcpServers": {
    "hearlate": {
      "command": "/Applications/Hearlate.app/Contents/Resources/python/bin/python3.12",
      "args": ["-IB", "/Applications/Hearlate.app/Contents/Resources/py/hearlate.py", "mcp"]
    }
  }
}
```

If you use a custom data directory, add `"env": {"MEETING_HOME": "/path/to/your/data"}`.

| Tool | Purpose |
| --- | --- |
| `list_meetings` | List meetings chronologically, with optional date filters |
| `search_meetings` | Search across all meetings |
| `list_todos` | List open action items, with an optional `days` window |
| `read_meeting` | Read a meeting's minutes or timestamped transcript |

When calling `read_meeting` with `part=transcript`, pass `from_time` to jump to a timestamp. If a long transcript returns `next_paragraph`, pass that integer as `paragraph` on the next call. Paragraph numbers are 1-based, take priority over `from_time`, and disambiguate multiple segments starting in the same second.
