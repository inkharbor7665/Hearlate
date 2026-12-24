# Hearlate · 会议翻译

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**简体中文** · [English](README.en.md)

Hearlate 把电脑里播放的发言实时翻成简体中文。macOS 版在菜单栏显示「译」，会后可生成带时间的双语全文、中文纪要和回听页面。另有一个独立的 [Windows 客户端](windows/)。

![字幕窗，显示上一句、当前译文和原文](docs/caption-full.png)

精简模式只显示当前译文。

![精简字幕窗](docs/caption-compact.png)

**开始前请取得参会者同意。** 系统音频包含所有应用播放的声音。关掉无关播放器和通知，尽量使用耳机。项目不附带 API 密钥、模型、签名证书或示例录音。

| 功能 | macOS | Windows |
| --- | --- | --- |
| 实时字幕 | xAI，断线时可切换到本机 MLX Whisper | xAI，断线时重连 |
| 中文翻译和纪要 | 默认 DeepSeek，可配置兼容接口 | DeepSeek |
| 录音 | 麦克风和系统声音分轨，导出双声道 M4A | 系统声音和可选麦克风，双声道 WAV |
| 存档 | Word、纯文本、HTML 回听 | 纯文本、HTML 回听 |
| 依赖 | Swift、Python、FFmpeg | Node.js、Electron |

## macOS 快速开始

需要 Apple Silicon Mac。构建目标为 macOS 14.4 及以上，实际可用版本也受 MLX 等依赖限制。准备好 Xcode 命令行工具、Python 3.10 或以上（建议 3.12）和带 ffprobe、libopus 的 FFmpeg。使用 Homebrew 时可运行以下命令安装缺少的依赖。

```bash
xcode-select --install
brew install python@3.12 ffmpeg
```

在项目根目录运行安装脚本。若已安装合适的 Python，直接运行 `./install.sh` 即可。Homebrew 安装的 Python 3.12 也可以显式指定。

```bash
PYTHON_BIN="$(brew --prefix python@3.12)/bin/python3.12" ./install.sh
```

脚本在用户数据目录创建独立的虚拟环境，通过 uv 或 pip 安装 [Python 依赖](requirements.txt)，下载默认 Whisper 模型，检查后写入本机配置。首次安装需要网络及数 GB 可用空间。安装位置默认为 `~/Applications/Hearlate.app`，无需 sudo。目标已存在时会停止。更新前先退出并移走旧的 `Hearlate.app`，保留用户数据目录即可。

### 准备个人密钥

在终端逐行运行，等系统提示后输入自己的密钥。保留每行末尾的 `-w`，避免把密钥记录在命令历史中。

```bash
security add-generic-password -U -s hearlate-xai -a "$USER" -w
security add-generic-password -U -s hearlate-chat -a "$USER" -w
```

第一项用于 xAI 语音识别。只用本机识别时可跳过第一项，并把 `live_asr` 和 `final_asr` 都设为 `whisper`。第二项用于 DeepSeek 翻译和纪要。缺少翻译密钥时，实时窗口可显示原文，完整的会后整理需要补好密钥后重试。

命令行启动时也可在进程环境中提供 `XAI_API_KEY`、`DEEPSEEK_API_KEY`，优先于钥匙串。Finder 启动的程序通常不会继承终端环境变量。不要把密钥写进配置、代码或要分享的日志。

### 开始和结束会议

1. 打开 `~/Applications/Hearlate.app`，在菜单栏点「译」。初次使用按系统提示允许麦克风和系统录音。
2. 选择「会议语言」。默认为自动识别，也可选英语、葡萄牙语、西班牙语或中文。可在「客户词库」中自行建立词库，初始为空。
3. 点「开始会议…」，填入可选的会议名和临时词。悬浮窗只显示系统声音一侧的发言。点击字幕回看本场记录，菜单可切换精简模式。
4. 点「结束会议」，等待后台整理。用「打开会议记录文件夹」找到存档。双击 `会议回听.html`，点时间跳转到录音对应位置。移动文件时把 `录音.m4a` 和回听页面放在一起。

正常存档还包含 `会议纪要.docx`、`全文_原文与中文.docx`、`全文.txt`。M4A 左声道为麦克风，右声道为系统声音。时间标签只校验能否对应到发言段落。涉及金额、日期、承诺或说话人归属时，请核对录音。

## 更多功能

- [选择识别和翻译服务](docs/services.md)：每家支持什么、会收到什么、怎样全部在本机运行。
- [命令行和接入 AI 工具](docs/command-line.md)：导入、导出、搜索、提问、重新识别，以及 MCP 服务。

## 数据流和隐私

- 使用 xAI 时，实时识别发送系统音频和词表。会后识别会分别发送两路录音的语音片段及词表。服务可能按量计费。
- **把识别切到本机仍会使用在线翻译和纪要。** 翻译服务可收到发言、上下文和词表。写纪要时还会收到会议名称、时间与转写记录。只填写会议所需的信息。
- 录音、转写、状态和存档都保存在本地，文件内容未由本应用加密。选择同步目录会受到系统或云盘同步规则影响。分享源码前检查隐藏文件、截图和压缩包。
- 会后整理会校验音轨数量和时长。全部成功后，仅将应用自己管理的临时录音移到废纸篓。可启用 `keep_raw` 保留。缺失翻译或纪要时保留原始录音和已生成的文件，恢复网络后可在菜单里「重新整理没整理完的会议」。

## macOS 配置

默认用户数据目录为 `~/Library/Application Support/Hearlate`，下文称为数据目录。修改该目录中的 `config.json` 后重新启动。完整默认值见 [defaults.json](meeting_translate/defaults.json)，Swift 和 Python 共用这一份。配置无效会阻止开始会议，避免使用意外的识别方式。

| 配置项 | 含义 |
| --- | --- |
| `language` | `auto`、`en`、`pt`、`es`、`zh` |
| `live_asr`、`final_asr` | 分别控制实时和会后识别，取值为 `xai` 或 `whisper` |
| `stt_model`、`whisper_model`、`model_cache` | 云端模型、本机模型标识或绝对目录、模型缓存目录 |
| `chat_base_url` | 可信的 HTTPS 服务根地址。程序会追加 `/chat/completions`，密钥和文本会发给该地址 |
| `live_model`、`final_model`、`summary_model` | 实时翻译、全文翻译和纪要模型 |
| `keychain_service`、`chat_key_service` | 两个钥匙串服务名称，只填写名称 |
| `meeting_context`、`vocabulary` | 可选会议背景和通用词表，用逗号分隔词条 |
| `customer_glossaries` | 词库名到词条字符串的映射。开始会议时可自动匹配、手动选择或只用通用词库 |
| `python`、`ffmpeg`、`ffprobe` | 安装脚本会记录这些程序的本机路径 |
| `output_dir`、`trash_dir`、`keep_raw` | 存档目录、废纸篓目录和原始录音保留开关 |
| `compact`、`echo_reduction` | 精简字幕窗和会后回声抑制。降噪只处理识别副本 |

目录支持绝对路径和 `~/`，相对路径从数据目录解析。词表按临时词、所选词库、通用词的顺序合并，去重后最多保留 100 个词，每个最多 50 个字符。以下是可以合并到配置中的示例，保留安装脚本写入的程序路径。

```json
{
  "language": "en",
  "output_dir": "~/Documents/MeetingNotes",
  "vocabulary": "Milestone, Review",
  "customer_glossaries": {"项目周会": "Sprint, Roadmap"},
  "keep_raw": true
}
```

### 自定义路径或离线安装

| 环境变量 | 用途 |
| --- | --- |
| `MEETING_INSTALL_DIR` | 安装目录，默认为 `~/Applications` |
| `MEETING_HOME` | 数据目录。自定义时安装和启动都要设置相同的绝对路径 |
| `MEETING_OUTPUT_DIR`、`MEETING_LOG_DIR` | 运行时覆盖存档和日志目录，默认是数据目录下的 `Archives`、`Logs` |
| `MEETING_KEEP_RAW=1` | 本次运行保留临时录音 |
| `PYTHON_BIN` | 用于创建默认运行环境的 Python |
| `MEETING_PYTHON` | 安装时指定已配好依赖的外部 Python，测试时也可指定该解释器 |
| `MEETING_FFMPEG`、`MEETING_FFPROBE` | 安装时指定外部工具路径 |
| `MEETING_WHISPER_MODEL` | 安装时选择模型仓库标识或已下载的模型目录 |
| `MEETING_SIGN_ID` | 构建时可选的本机签名身份。默认使用临时签名，重编后系统可能再次要求录音权限 |

已有 Python 环境和本地模型时，可按下面的方式安装。替换路径后再运行。离线安装只检查现有依赖和模型。

```bash
MEETING_PYTHON="$HOME/venvs/meeting/bin/python" \
MEETING_WHISPER_MODEL="$HOME/Models/whisper-large-v3-turbo" \
./install.sh --offline
```

### 故障排查

- **看不到字幕**　检查菜单栏识别状态、会议语言和系统录音权限。没有 xAI 密钥时检查本机模型是否完整。
- **整理失败**　检查数据目录中的 `Logs/finalize.log`、`status/` 和 `录制中/`。暂时不要删除录音。云端明确返回无语音时会留空，超时或缺少逐词时间时会尝试重试和本机补认。
- **查错误码**　会后整理的错误在 `Logs/finalize.log`，开会时的错误在 `Logs/app.log`。日志只记错误类型和错误码，不记服务返回的正文。常见原因见下表。
- **单独重新整理**　默认安装后可在源码根目录运行以下命令，参数应为包含 `meta.json` 和至少一条原始 WAV 音轨的会议目录。命令会按照本机配置调用服务，并在输入目录写入锁文件和转写结果。

```bash
DATA="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
MEETING_KEEP_RAW=1 "$DATA/venv/bin/python" -IB finalize.py "$DATA/录制中/会议目录名"
```

| 日志内容 | 常见原因 |
| --- | --- |
| `MissingKeyError` | 钥匙串里没有对应的密钥 |
| `HTTP 400` | xAI 密钥无效，或模型名、参数有误 |
| `HTTP 401` | DeepSeek 密钥无效 |
| `HTTP 402` | DeepSeek 余额不足 |
| `HTTP 403` | 账号没有权限 |
| `HTTP 429` | 请求太频繁，或额度已用完 |
| `HTTP 5xx` | 服务端故障，稍后重新整理 |
| `URLError`、`TimeoutError`、`NSURLErrorDomain` | 网络不通或超时。后面带 HTTP 错误码时，以错误码为准 |

## Windows

<img src="docs/windows-home.png" width="420" alt="Windows 主界面">

使用 Node.js 22 和 npm，在 PowerShell 中进入项目根目录。以下命令安装锁定的依赖并启动 Electron 客户端。

```powershell
Set-Location windows
npm ci
npm start
```

首次使用时在应用内填写自己的 xAI 和 DeepSeek 密钥。程序通过 Electron 的 `safeStorage` 保存密钥，系统加密不可用时会拒绝保存。可从「管理密钥」更换或移除。录音需要系统播放设备正常工作，麦克风可选。系统可能显示屏幕共享提示，应用只保存音频。

默认应用数据在 `%APPDATA%\Hearlate`，会议记录在当前用户「文档」下的 `Hearlate`。可分别用环境变量 `MEETING_HOME`、`MEETING_OUTPUT_DIR` 指定绝对目录。Windows 使用独立代码，不读取 macOS 的 JSON 配置，也没有本机 Whisper 后备。

## 开发与测试

欢迎提问题和改进，先看[贡献指南](CONTRIBUTING.md)。安全问题按[安全说明](SECURITY.md)私下报告。版本变化见[更新日志](CHANGELOG.md)。推送到 `main` 或提 PR 时会自动运行下面的测试。

- `./build.sh` 或 `./build.sh --dry` 只在新建的临时目录编译、签名、校验，最后输出应用路径。不会安装或启动。
- `bash tests/run.sh` 在 macOS 桌面会话运行 Swift 与 Python 离线测试。需要 Swift、NumPy、FFmpeg、ffprobe 和系统自带的 textutil。测试使用临时数据目录、合成输入和模拟服务，无需密钥或模型。
- `bash tests/preview.sh` 在临时目录生成两种字幕窗预览，`docs/` 里的字幕截图就是这样生成的，内容是虚构的。
- 在 `windows/` 安装依赖后运行 `npm test`。界面测试需要 Google Chrome，Electron 测试需要桌面会话。测试覆盖密钥存取逻辑、音频缓冲、字幕、失败重试、回听页和进程通信。
- 已安装 Ruff 时可运行 `ruff check .` 和 `ruff format --check .`。

| 源码 | 职责 |
| --- | --- |
| `MeetingTranslate.swift`、`Configuration.swift` | 菜单栏、录音、实时服务和配置 |
| `LiveRouting.swift`、`Glossary.swift`、`CaptionHistory.swift` | 断线补听、词表合并、字幕回看 |
| `live_worker.py`、`finalize.py` | Swift 启动的两个命令行入口 |
| `meeting_translate/config.py`、`defaults.json` | 路径解析、默认值、配置校验和日志 |
| `audio.py`、`local.py`、`live.py`、`cloud.py` | 音频分段、本机识别、实时工作进程、云端接口 |
| `transcription.py`、`quality.py`、`translation.py` | 分段重试、去重与校验、翻译和纪要 |
| `pipeline.py`、`archive.py` | 会后任务、状态恢复、文件生成和存档验证 |
| `windows/` | 独立的 Electron 客户端和测试 |

## 许可证

项目源码采用 [MIT 许可证](LICENSE)。第三方组件、模型及云服务按各自条款使用。
