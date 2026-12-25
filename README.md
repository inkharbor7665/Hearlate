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
| 实时字幕 | xAI，断线时重连。装了可选的本机识别后自动切换过去 | xAI，断线时重连 |
| 中文翻译和纪要 | 默认 DeepSeek，可配置兼容接口 | DeepSeek |
| 录音 | 麦克风和系统声音分轨，导出双声道 M4A | 系统声音和可选麦克风，双声道 WAV |
| 存档 | Word、纯文本、HTML 回听 | 纯文本、HTML 回听 |
| 安装 | 下载 DMG，不用另装别的 | 下载安装包，不用另装别的 |

## 安装 macOS 版

需要 Apple 芯片的 Mac，macOS 14.4 或以上。不用装 Python、FFmpeg 或命令行工具。

1. 到[下载页](https://github.com/inkharbor7665/Hearlate/releases/latest)下载名字以 `macOS-arm64.dmg` 结尾的文件，打开后把 Hearlate 拖进「应用程序」。
2. 双击 Hearlate。应用还没有做苹果公证，系统会提示无法验证，点「完成」。
3. 打开「系统设置 → 隐私与安全性」，拉到最下面，在 Hearlate 旁边点「仍要打开」。只有第一次需要这样放行。
4. 在弹出的设置窗口里填两个密钥，点「保存并检查」。图标是屏幕右上角的「译」。

### 准备两个密钥

设置窗口里有「获取密钥」按钮，会打开对应的网站。两家都要自己注册，按用量收费。

| 密钥 | 用来做什么 | 不填会怎样 |
| --- | --- | --- |
| xAI | 把声音变成文字 | 不能开会，除非装了本机识别 |
| DeepSeek | 翻译成中文、写纪要 | 只显示原文，会后整理要等填好密钥再重试 |

密钥保存在 macOS 钥匙串里，不会写进配置或日志。以后点菜单栏的「译 → 设置…」更换或移除。

### 本机识别（可选）

在设置窗口点「安装」，会下载约 2 GB 的语音识别组件和模型，需要 6 GB 空余空间。装好后，断网时自动接着出字幕，没有 xAI 密钥也能开会。翻译和纪要仍然要联网。

### 更新和卸载

- **更新**　退出 Hearlate，用新版覆盖「应用程序」里的旧版。会议记录、设置和密钥都会保留。系统可能要你再放行一次，并重新允许录音。
- **卸载**　先在设置里移除密钥，再把应用拖进废纸篓。会议记录和设置在 `~/Library/Application Support/Hearlate`，不需要时自己删除。

### 从源码安装

只需要 Xcode 命令行工具。没装过时先运行 `xcode-select --install`，再在项目根目录运行：

```bash
./install.sh
```

脚本会下载一份固定版本的 Python 放进应用里，然后安装到 `~/Applications/Hearlate.app`，不需要 sudo。目标已存在时会停止，不覆盖。加上 `--with-local` 可同时装好本机识别。

## 使用 macOS 版

### 开始和结束会议

1. 打开 Hearlate，在菜单栏点「译」。初次使用按系统提示允许麦克风和系统录音。
2. 选择「会议语言」。默认为自动识别，也可选英语、葡萄牙语、西班牙语或中文。可在「客户词库」中自行建立词库，初始为空。
3. 点「开始会议…」，填入可选的会议名和临时词。悬浮窗只显示系统声音一侧的发言。点击字幕回看本场记录，菜单可切换精简模式。
4. 点「结束会议」，等待后台整理。用「打开会议记录文件夹」找到存档。双击 `会议回听.html`，点时间跳转到录音对应位置。移动文件时把 `录音.m4a` 和回听页面放在一起。

正常存档还包含 `会议纪要.docx`、`全文_原文与中文.docx`、`全文.txt`。M4A 左声道为麦克风，右声道为系统声音。时间标签只校验能否对应到发言段落。涉及金额、日期、承诺或说话人归属时，请核对录音。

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
| `python` | 留空时用应用自带的 Python。填自己的解释器时，要自行装好 [requirements.txt](requirements.txt) 和 [requirements-local.txt](requirements-local.txt) 里的依赖 |
| `output_dir`、`trash_dir`、`keep_raw` | 存档目录、废纸篓目录和原始录音保留开关 |
| `compact`、`echo_reduction` | 精简字幕窗和会后回声抑制。降噪只处理识别副本 |

目录支持绝对路径和 `~/`，相对路径从数据目录解析。词表按临时词、所选词库、通用词的顺序合并，去重后最多保留 100 个词，每个最多 50 个字符。以下是可以合并到配置中的示例。

```json
{
  "language": "en",
  "output_dir": "~/Documents/MeetingNotes",
  "vocabulary": "Milestone, Review",
  "customer_glossaries": {"项目周会": "Sprint, Roadmap"},
  "keep_raw": true
}
```

### 自定义路径

| 环境变量 | 用途 |
| --- | --- |
| `MEETING_INSTALL_DIR` | `install.sh` 的安装目录，默认为 `~/Applications` |
| `MEETING_HOME` | 数据目录。自定义时安装和启动都要设置相同的绝对路径 |
| `MEETING_OUTPUT_DIR`、`MEETING_LOG_DIR` | 运行时覆盖存档和日志目录，默认是数据目录下的 `Archives`、`Logs` |
| `MEETING_KEEP_RAW=1` | 本次运行保留临时录音 |
| `XAI_API_KEY`、`DEEPSEEK_API_KEY` | 从命令行启动时提供密钥，优先于钥匙串。从访达打开的应用读不到 |
| `MEETING_KEYCHAIN` | 改用指定的钥匙串文件，供开发和测试使用 |
| `MEETING_SIGN_ID` | 构建时可选的本机签名身份。默认使用临时签名，重编后系统可能再次要求录音权限 |
| `MEETING_BUILD_CACHE` | 构建时存放 Python 安装包的目录，默认为 `~/Library/Caches/Hearlate-build` |

已经有 MLX Whisper 模型时，先把 `whisper_model` 设为模型目录的绝对路径，再安装本机识别，就不会重新下载模型。

### 故障排查

- **打不开，提示无法验证**　按[安装步骤](#安装-macos-版)第 3 步放行。看不到「仍要打开」时，先双击一次应用再回来看。
- **看不到字幕**　检查菜单栏识别状态、会议语言和系统录音权限，再到「设置…」看密钥是否已保存。
- **本机识别装不上**　检查网络和磁盘空间后再点一次「安装」，已下载的部分会接着用。错误类型在 `Logs/local-install.log`。
- **整理失败**　检查数据目录中的 `Logs/finalize.log`、`status/` 和 `录制中/`。暂时不要删除录音。云端明确返回无语音时会留空，超时或缺少逐词时间时会重试，装了本机识别时再由本机补认。网络或密钥有问题时会停下来，重新整理只补没认完的部分。
- **查错误码**　会后整理的错误在 `Logs/finalize.log`，开会时的错误在 `Logs/app.log`。日志只记错误类型和错误码，不记服务返回的正文。常见原因见下表。
- **单独重新整理**　一般用菜单里的「重新整理没整理完的会议」即可。需要在终端里运行时用以下命令，参数应为包含 `meta.json` 和至少一条原始 WAV 音轨的会议目录。命令会按照本机配置调用服务，并在输入目录写入锁文件和转写结果。

```bash
RES="/Applications/Hearlate.app/Contents/Resources"
DATA="${MEETING_HOME:-$HOME/Library/Application Support/Hearlate}"
MEETING_KEEP_RAW=1 "$RES/python/bin/python3.12" -IB "$RES/py/finalize.py" "$DATA/录制中/会议目录名"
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

1. 到[下载页](https://github.com/inkharbor7665/Hearlate/releases/latest)下载名字以 `Windows-x64.exe` 结尾的文件，双击安装，不需要管理员权限。
2. 安装包没有代码签名。Windows 提示已保护你的电脑时，点「更多信息 → 仍要运行」。
3. 打开后填 xAI 和 DeepSeek 两个密钥，旁边的「获取密钥」会打开对应网站。

程序通过 Electron 的 `safeStorage` 保存密钥，系统加密不可用时会拒绝保存。可从「管理密钥」更换或移除。录音需要系统播放设备正常工作，麦克风可选。系统可能显示屏幕共享提示，应用只保存音频。

默认应用数据在 `%APPDATA%\Hearlate`，会议记录在当前用户「文档」下的 `Hearlate`。可分别用环境变量 `MEETING_HOME`、`MEETING_OUTPUT_DIR` 指定绝对目录。Windows 使用独立代码，不读取 macOS 的 JSON 配置，也没有本机识别。

从源码运行需要 Node.js 22。在 PowerShell 中进入项目根目录，运行：

```powershell
Set-Location windows
npm ci
npm start
```

## 开发与测试

欢迎提问题和改进，先看[贡献指南](CONTRIBUTING.md)。安全问题按[安全说明](SECURITY.md)私下报告。版本变化见[更新日志](CHANGELOG.md)。推送到 `main` 或提 PR 时会自动运行下面的测试。

- `./build.sh` 或 `./build.sh --dry` 只在新建的临时目录编译、签名、校验，最后输出应用路径。不会安装或启动。这样构建的应用不含 Python，加上 `--with-runtime` 才是完整应用。
- `bash tests/run.sh` 在 macOS 桌面会话运行 Swift 与 Python 离线测试，只需要 Xcode 命令行工具。本机没有带 NumPy 的 Python 时，会下载发布版用的那一份。测试使用临时数据目录、临时钥匙串、合成输入和模拟服务，无需密钥或模型。
- `./package.sh` 生成 macOS 的 DMG，在 `windows/` 里运行 `npm run dist` 生成 Windows 安装包，都放在 `dist/`。
- 推送 `v` 加版本号的标签后，自动构建两端安装包并建一个草稿发布，检查后手动发布。标签要和两端版本号、[更新日志](CHANGELOG.md)里的版本一致。
- `bash tests/preview.sh` 在临时目录生成设置窗口和两种字幕窗的预览，`docs/` 里的字幕截图就是这样生成的，内容是虚构的。
- 在 `windows/` 安装依赖后运行 `npm test`。界面测试需要 Google Chrome，Electron 测试需要桌面会话。测试覆盖密钥存取逻辑、音频缓冲、字幕、失败重试、回听页和进程通信。
- 已安装 Ruff 时可运行 `ruff check .` 和 `ruff format --check .`。

| 源码 | 职责 |
| --- | --- |
| `MeetingTranslate.swift`、`Configuration.swift` | 菜单栏、录音、实时服务和配置 |
| `Settings.swift`、`install_local.py` | 设置窗口、密钥存取、安装可选的本机识别 |
| `runtime.sh`、`package.sh` | 准备随应用打包的 Python，生成 DMG |
| `LiveRouting.swift`、`Glossary.swift`、`CaptionHistory.swift` | 断线补听、词表合并、字幕回看 |
| `live_worker.py`、`finalize.py` | Swift 启动的两个命令行入口 |
| `meeting_translate/config.py`、`defaults.json` | 路径解析、默认值、配置校验和日志 |
| `audio.py`、`local.py`、`live.py`、`cloud.py` | 音频分段、本机识别、实时工作进程、云端接口 |
| `transcription.py`、`quality.py`、`translation.py` | 分段重试、去重与校验、翻译和纪要 |
| `pipeline.py`、`archive.py` | 会后任务、状态恢复、文件生成和存档验证 |
| `windows/` | 独立的 Electron 客户端和测试 |

## 许可证

项目源码采用 [MIT 许可证](LICENSE)。第三方组件、模型及云服务按各自条款使用。
