# 选择识别和翻译服务

Hearlate 把两件事分开：**语音识别**（声音变文字）和**翻译与纪要**（文字变译文、纪要）。两边可以各选一家，也可以都用本机的。

接口按各家 2026 年 12 月的官方文档编写，用本机模拟服务测试过。**还没有逐家用真实账号验证。** 换服务后先点设置里的「测试」，再用一小段录音试一次。

## 语音识别

| 服务 | `live_asr` / `final_asr` | 开会时 | 会后区分发言人 | 会后时间精度 |
| --- | --- | --- | --- | --- |
| xAI Grok | `xai` | 边说边出字 | 否 | 逐词 |
| OpenAI | `openai` | 边说边出字 | 否 | 按段 |
| Deepgram | `deepgram` | 边说边出字 | 是 | 逐词 |
| ElevenLabs Scribe | `elevenlabs` | 边说边出字 | 是 | 逐词 |
| AssemblyAI | `assemblyai` | 边说边出字 | 是 | 逐词 |
| Soniox | `soniox` | 边说边出字 | 是 | 逐词 |
| Google Gemini | `gemini` | 说完一句出一句 | 是 | 逐词 |
| 阿里云百炼（千问语音） | `qwen` | 说完一句出一句 | 否 | 按段 |
| Groq Whisper | `groq` | 说完一句出一句 | 否 | 逐词 |
| Mistral Voxtral | `mistral` | 说完一句出一句 | 否 | 按句 |
| 硅基流动 SenseVoice | `siliconflow` | 说完一句出一句 | 否 | 按段 |
| 其他兼容 OpenAI 的服务 | `custom` | 说完一句出一句 | 否 | 看服务返回什么 |
| Mac 自带识别 | `system` | 边说边出字 | 否 | 逐词 |
| 本机 Whisper | `whisper` | 边说边出字 | 否 | 按句 |

- 「说完一句出一句」的服务没有流式接口。Hearlate 在本机判断停顿，把每句单独上传，所以没有草稿，字幕会晚一点。
- 「按段」指服务不给时间。Hearlate 按停顿把录音切成小段再上传，时间标到每一段的开头。
- 区分发言人要打开 `diarize`，只用在对方那一路声音上。线下会议不用打开也会区分，但同样要选表里支持的服务；不支持的服务会把所有人都记成「发言人」。发言人显示成「对方 1」「对方 2」，可以改成真名。
- AssemblyAI 的实时识别按连接时长计费，没人说话时也在计时。
- Soniox 会后识别要先上传文件，拿到结果后 Hearlate 会让它删掉文件和记录。Gemini 会后识别时，Hearlate 会要求它不保存这次请求。

### 在本机识别

两种都不用密钥，声音不离开这台电脑。云端断线时，也由它们顶上，优先用 Whisper。

| | Mac 自带识别 | 本机 Whisper |
| --- | --- | --- |
| 系统 | macOS 26 以上 | macOS 14.4 以上 |
| 下载 | 每种语言一个语音包，由系统下载和存放 | 约 2 GB |
| 语言 | 中、英、日、韩、葡、西、法、德、意、印地语、粤语 | 更多 |
| 速度（M4 实测） | 10 分钟录音约 4 秒 | 10 分钟录音约 26 秒 |

会议语言设为自动识别时，Mac 自带识别会用已经下载的几种语言各听一小段，挑最像的一种。语音包可以在设置里下载，也可以用 `hearlate speech-pack --install pt`。

用 Mac 自带识别时，如果有人说的不是所选语言，它会用已下载的其他语音包再认一遍，明显更像另一种语言就换过去，开会时和会后都一样。字幕会在那句话说完一两秒后出来。只能在已下载的语音包之间换，所以会上可能说到的语言都要先下载。

## 翻译与纪要

`chat_provider` 可以填：`deepseek`、`openai`、`anthropic`、`gemini`、`xai`、`groq`、`mistral`、`openrouter`、`qwen`、`zhipu`、`moonshot`、`siliconflow`、`ollama`、`lmstudio`、`custom`。

- **Ollama、LM Studio** 在本机运行，不用密钥，发言内容不出这台电脑。先在里面下载好模型，再到设置里选。
- **custom** 用来接其他兼容 OpenAI 的服务，要自己填 `chat_base_url` 和模型名。除了本机地址，只接受 HTTPS。
- 三个模型可以分开选：`live_model` 翻译字幕，要快；`final_model` 翻译全文；`summary_model` 写纪要和回答问题，要好。
- **备用服务商**（`fallback_provider`）在主服务出错时顶上，所以它也会收到会议内容。实时字幕在主服务连续失败 3 次后，先用备用的顶 1 分钟，再试主服务。会后翻译、纪要和提问，每次主服务失败就改问备用的。

## 各家会收到什么

| 时候 | 识别服务收到 | 翻译服务收到 |
| --- | --- | --- |
| 开会时 | 电脑播放的声音、词表 | 对方的发言、前几句上下文、词表、会议背景 |
| 会后整理 | 两路录音的片段、词表 | 全部发言、你在会上记的笔记、会议名、时间、词表、会议背景。没填会议名时，再发一次写好的纪要来起名 |
| 针对一场会议提问 | 无 | 那场会议的记录、你的笔记和问题 |
| 跨会议提问、汇总 | 无 | **多场会议**的记录或纪要。提问时也带上你的笔记 |
| 起草会后邮件 | 无 | 那场会议的纪要、会议背景。没有纪要时发记录 |
| 会前提醒 | 无 | 以前相关会议的纪要，最多 10 场 |
| 猜发言人名字、挑专有名词、分话题 | 无 | 那场会议的记录 |
| 会中帮手 | 无 | 最近几分钟对方的发言、你写的话 |

只填写会议需要的背景和词表。各家怎样保存和使用这些内容，以它们自己的条款为准。识别选 `system` 或 `whisper`、翻译选 Ollama 或 LM Studio，并且没设云端的备用服务商时，会议内容不会发给任何云端服务。

### 遮住号码

在「设置… → 服务」里打开「遮住号码」，或在配置里写 `"hide_numbers": true`，手机号、邮箱、身份证号和银行卡号会先换成代号，再发给翻译服务，回来后换回原样。模型在本机运行时不用遮。

它挡不住这些：

- 姓名、公司名、地址、护照号，以及分几句念完的号码，照样会发出去。
- 云端识别收到的是声音，里面的号码遮不了。要连声音也不外发，识别请选 `system` 或 `whisper`。

## 相关配置

写在数据目录的 `config.json`，也可以在设置窗口里改。

| 配置项 | 含义 |
| --- | --- |
| `stt_live_model`、`stt_model` | 实时、会后识别用的模型。留空用默认的 |
| `stt_base_url`、`chat_base_url` | 换成别的地址，比如自己的中转服务或其他地区的入口。**密钥和内容会发到这个地址** |
| `target_language` | 译文语言，默认 `zh-Hans` |
| `diarize` | 会后区分发言人 |
| `fallback_provider`、`fallback_model` | 备用翻译服务和模型 |
| `summary_template`、`summary_instructions` | 纪要模板和补充要求 |
| `auto_title` | 没填会议名时，按纪要自动起一个 |
| `hide_numbers` | 发给翻译服务前遮住号码，默认关，见上文[遮住号码](#遮住号码) |
| `replacements` | 改错词。`{"认错的写法": "正确写法"}`，实时字幕和会后整理都会改 |
| `notes_dir` | 整理后在这个文件夹里也放一份 Markdown，比如 Obsidian 的库。文件夹要先建好。在那里改过、挪走或删掉的笔记不会再动 |
| `exports` | 整理后自动多存哪些格式，见[命令行说明](command-line.md) |

密钥存在 macOS 钥匙串里，不写进配置。从命令行启动时也可以用环境变量，名字见 [providers.json](../meeting_translate/providers.json) 里的 `env`。

## 想加一家服务

兼容 OpenAI 的服务只要在 `providers.json` 里加一项。其他接口还要在 `speech.py` 写会后识别的收发格式；有流式接口的，再在 `LiveSpeech.swift` 加一个 `SpeechDialect`。Mac 自带识别的小程序在 `system-speech/`，编译它需要 macOS 26 以上的 SDK。`tests/test_providers.py` 和 `tests/SpeechTests.swift` 里有现成的模拟服务可以照着写测试。

## 发到群里

在群设置里加一个自定义机器人，把它给的地址填进来。地址里带着令牌，和密钥一样存在钥匙串。

| 发到 | 钥匙串服务名 | 说明 |
| --- | --- | --- |
| 飞书 | `hearlate-push-feishu` | 开了签名校验的，把密钥存进 `hearlate-push-feishu-secret` |
| 钉钉 | `hearlate-push-dingtalk` | 用加签的，把 `SEC` 开头的密钥存进 `hearlate-push-dingtalk-secret` |
| 企业微信 | `hearlate-push-wecom` | 超过 4096 字节会分成几条 |
| Slack | `hearlate-push-slack` | 用 Incoming Webhook 地址 |
| 自己的服务 | `hearlate-push-webhook` | 收到 JSON：会议名、时间、时长、语言、纪要和待办 |

机器人的安全设置选关键词时，填「会议纪要」。**只发纪要和待办，不发逐字记录和录音。**
