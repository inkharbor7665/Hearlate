# Hearlate · 会议翻译

[![tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**简体中文** · [English](README.en.md) · [Español](README.es.md) · [Português (BR)](README.pt-BR.md)

Hearlate 给要把外语会议听成中文的人用：电脑里播放的发言实时翻成中文字幕，会后生成带时间的双语全文、纪要和回听页面。界面和译文默认中文，也支持英语、西班牙语和葡萄牙语。macOS 版常驻菜单栏，在主窗口里看、搜、问；另有一个独立的 [Windows 客户端](windows/)。两端都直接录制系统声音，不会有机器人加入会议。

**下载 1.0.8**　[在线体验示例](https://inkharbor7665.github.io/Hearlate/?lang=zh)　[macOS · Apple 芯片](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-macOS-arm64.dmg)　[Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe)　[离线示例包](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Demo.zip)　[SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt)

> **界面语言：** macOS 版默认显示简体中文界面，译成中文。第一次打开时，主窗口上方可以改成 English、Español 或 Português (BR)，译文语言跟着换。以后在「设置 → 通用」里换，也可以选「跟随系统」。从旧版升级的，原来的语言不变。Windows 客户端只有中文界面。

## 一分钟试一场双语商务谈判

直接打开[在线示例](https://inkharbor7665.github.io/Hearlate/?lang=zh)（界面支持英、西、葡、中四种语言，对话原文可选英语、西语或葡语），或在应用里点「体验示例会议」、解压离线示例包打开 `index.html`。无需安装、API 密钥、麦克风或系统录音权限。字幕和译文取自虚构对话，纪要和待办由本机规则提取。用系统自带的对应语言语音朗读，缺少可用语音时只播放字幕。关闭后示例恢复原状。

1. 点「播放示例」，听 Elena 说 48,500 美元报价是否含运费。点时间可从那句话再听，也可以在播放栏里切换原文语言。
2. 搜索「运费」，对照初轮的 51,000 美元报价。清空搜索，查看付款条件和交期。
3. 打开「待办」，核实谁答应发合同、谁确认运费，再勾掉已完成的事。

![两场虚构商务谈判的商务核对页](docs/review.png)

### 用自己的会议做商务核对

在「商务核对」中选择一场已整理的会议，也可以并排打开上次谈判。筛选报价与数量、付款条件、交期与承诺，勾选「只看待核对」查找可能的错译。纪要中有效的时间可以跳回录音。核对在本机进行，数字、币种、单位和日期规则可能漏报或误报，请以原话为准。

开会前可选择客户词库。Mac 在「设置 → 词库」管理，Windows 填好本场词表后点「另存词库」。使用云服务时，所选词条可能发给服务商。真实会议勾选的待办会保存在本机，Windows 保存在该场会议的 `跟进.json` 中。

## 实时字幕与会议记录

![字幕窗，显示前几句、当前译文和原文](docs/caption-full.png)

精简模式只显示当前译文。

![精简字幕窗](docs/caption-compact.png)

主窗口里是全部会议。点绿色的时间，就从那一刻放录音。

![主窗口，左边是会议列表，右边是纪要、各人说话时长和播放条](docs/main-window.png)

**开始前请取得参会者同意。** 系统音频包含所有应用播放的声音。关掉无关播放器和通知，尽量使用耳机。项目不附带 API 密钥、模型、签名证书或示例录音。

| 功能 | macOS | Windows |
| --- | --- | --- |
| 实时字幕 | 12 种云端服务，或在本机识别。断线时重连，装了本机识别会自动换过去 | 仅支持 xAI，断线时重连 |
| 翻译和纪要 | 15 种服务，包括本机的 Ollama 和 LM Studio | xAI Grok 或 DeepSeek |
| 录音 | 麦克风和系统声音分轨，导出双声道 M4A | 系统声音和可选麦克风，双声道 WAV |
| 存档 | Word、纯文本、HTML 回听、字幕、Markdown | 纯文本、HTML 回听 |
| 依赖 | 自带 Python，不用另装 | 安装包自带 Electron |

## 安装 macOS 版

需要 Apple 芯片的 Mac，macOS 14.4 或以上。不用装 Python、FFmpeg 或命令行工具。

1. 到[下载页](https://github.com/inkharbor7665/Hearlate/releases/latest)下载名字以 `macOS-arm64.dmg` 结尾的文件，打开后把 Hearlate 拖进「应用程序」。
2. 双击 Hearlate。应用还没有做苹果公证，系统会提示无法验证，点「完成」。
3. 打开「系统设置 → 隐私与安全性」，拉到最下面，在 Hearlate 旁边点「仍要打开」。只有第一次需要这样放行。
4. 在主窗口的「开会前检查」确认权限。支持的 Mac 可直接选「免费」下载语言包，或选「自带 API」快速连接。关掉窗口后，从菜单栏的 Hearlate 图标找回来。

### 选择识别和翻译服务

Hearlate 把**语音识别**和**翻译与纪要**分开：两边可以各任选一家云端服务，也可以在本机识别，或者用本机模型（Ollama / LM Studio）翻译。各家的能力、流式支持和隐私边界见[选择识别和翻译服务](docs/services.md)。

**免费**（支持的 macOS 26 及以上设备默认选中）用 Mac 自带的语音识别和 Apple 翻译。先下载所需的语言包。会后可复制全文交给 AI 写纪要。也可选本机 Hy-MT 或 Google 翻译，选 Google 时文字会发往 Google。

**自带 API**（旧版 macOS 默认选中）在「快速连接」里支持一键选用一条龙服务商（推荐 **xAI Grok** 或 **OpenAI**，也支持 **Google Gemini**、**阿里云百炼**、**Groq**、**Mistral**），只需一把密钥，粘贴并验证，成功后保存。识别、翻译和自动纪要都发给所选服务商，按量收费。也可在「自定义服务组合」里混搭其他服务商。下表适用于自带 API。

| 角色 | 用来做什么 | 不配会怎样 |
| --- | --- | --- |
| 语音识别（云端或本机） | 把声音变成文字 | 不能开会，除非改用本机识别 |
| 翻译与纪要（云端或本机模型） | 翻译字幕、写纪要 | 只显示原文，会后整理要等配好再重试 |

使用云端服务时需要自己注册账号，按用量收费，设置里的「获取密钥」会打开对应服务商的页面。密钥保存在 macOS 钥匙串里，不会写进配置或日志。

### 本机识别（可选）

实时和会后识别都选本机时，声音留在这台 Mac。翻译和纪要仍然要联网，除非也换成 Ollama 或 LM Studio。

- **Mac 自带识别**　要 macOS 26 或以上。在「设置… → 服务」里下载要用的语音包。
- **本机 Whisper**　在同一页点「安装」，会下载约 2 GB 的组件和模型，需要 6 GB 空余空间。

准备好以后，断网时会自动接着出字幕。

### 更新和卸载

- **更新**　每天查一次有没有新版，有的话在主窗口和菜单里提醒，不会自动下载或安装。更新时退出 Hearlate，用新版覆盖「应用程序」里的旧版。会议记录、设置和密钥都会保留。系统可能要你再放行一次，并重新允许录音。
- **卸载**　先在设置里移除密钥，再把应用拖进废纸篓。会议记录和设置在 `~/Library/Application Support/Hearlate`，不需要时自己删除。

### 从源码安装

只需要 Xcode 命令行工具。没装过时先运行 `xcode-select --install`，再在项目根目录运行：

```bash
./install.sh
```

脚本会下载一份固定版本的 Python 放进应用里，然后安装到 `~/Applications/Hearlate.app`，不需要 sudo。目标已存在时会停止，不覆盖。加上 `--with-local` 可同时装好本机识别。

## 使用 macOS 版

### 开会

1. 在主窗口点「开始会议」，或点菜单栏的「菜单栏图标 → 开始会议…」。会议名称和这场的专有名词都可以不填。几个人围着一台 Mac 开会时，把「会议方式」改成线下会议，字幕就听麦克风。
2. 看一眼「开会前检查」。初次使用时，按提示允许麦克风和系统录音，也可以先「试音」。
3. 点「开始录音」。字幕窗只显示对方的发言。鼠标移上去会出现工具条，可以调字号、切精简模式、标重点、回看、结束。
4. 点字幕回看本场内容。在下面可以随手记一句，也可以问「刚才说了什么」、让它帮忙接话，或把想说的话翻成对方的语言。
5. 语言选错、一直没有字时，字幕窗会提醒。开着会也能在「菜单栏图标 → 会议语言」里换，没认出来的最近一分钟会重听。
6. 点「结束」，等后台整理。整理好后，字幕窗和菜单里都能打开。

Zoom、Teams、腾讯会议等在用麦克风时，会问一声要不要录，点了才录。不想被问，在「设置… → 通用」里关掉。开始录音和标重点都可以设全局快捷键，默认没有设。

### 会后

- **录音缺失**　Mac 会标出麦克风和电脑声音各自缺失的时段。点开时间，从中断前两秒回听。恢复录音后，丢失的声音无法补回。
- **看和听**　纪要里标出了数字、金额和日期。你在会上记的话、标的重点，还有各人说了多久，都在同一页。长会议可以点「分话题」，按目录跳着听。
- **待办**　各场会议没做完的事合在一张清单里，做完就勾掉，也可以放进 Mac 的「提醒事项」。
- **搜和问**　搜索全部会议，或针对一场、全部会议提问，答案标出处。开会前可以在「以前谈到哪了」看一页提醒。
- **改**　改会议名和发言人名字，改认错的词，换模板重写纪要，换语言重译，用录音重新识别，挑专有名词加进词库。
- **带走**　导出字幕、Markdown、表格等 6 种格式，起草跟进邮件，或把纪要发到飞书、钉钉、企业微信、Slack 群，发之前会再问一次。在全文里右键一段话，可以把那一段录音存成文件。
- **导入**　已有的录音和视频也能整理，可以一次选多个文件或整个文件夹，只读原文件。
- **清理**　在「设置… → 通用」里看录音占多少空间，把旧录音移到废纸篓，文字和纪要留着。

每场会议存成一个文件夹，里面有 `会议回听.html`、`会议纪要.docx`、`全文_原文与中文.docx`、`全文.txt` 和 `录音.m4a`。文件名跟随第一次整理时的界面语言，以后换界面语言也不会变。移动时把录音和回听页面放在一起。M4A 左声道为麦克风，右声道为系统声音。

**纪要由 AI 整理，会有认错的词。** 时间标签只校验能否对应到发言段落。涉及金额、日期、承诺或说话人归属时，请核对录音。

以上整理工作在命令行里也能做，还可以让 Claude 等 AI 工具查会议记录，见[命令行和接入 AI 工具](docs/command-line.md)。

## 数据流和隐私

- 用云端识别时，实时识别发送系统音频和词表。会后识别会分别发送两路录音的语音片段及词表。服务可能按量计费。
- **把识别切到本机仍会使用在线翻译和纪要**，除非翻译也选 Ollama 或 LM Studio。翻译服务可收到发言、上下文和词表。写纪要时还会收到会议名称、时间、转写记录和你记的笔记。设了备用服务商，主服务出错时它也会收到这些。各项功能分别发送什么，见[各家会收到什么](docs/services.md#各家会收到什么)。
- 配了翻译服务时，**实时纪要、字幕二次校准和专有名词纠错默认打开**。它们在开会时持续把发言、译文和词表发给翻译服务，实时纪要还会发你的笔记和会议名，会增加调用量和费用。可在「设置… → 通用」和「设置… → 字幕」里分别关掉。免费路线不会为它们调用在线服务。
- 「屏幕共享时隐藏窗口」只是向系统提出请求。较新的 macOS 和一些会议软件不理会，对方仍可能看到。重要会议请只共享单个窗口。
- 在「设置… → 服务」里打开「遮住号码」，手机号、邮箱、身份证号和银行卡号会先换成代号再发给翻译服务。姓名和地址遮不住，云端识别也会听到原声。
- 放进「提醒事项」只新增，不改也不删已有的提醒。
- 从日历填会议名称默认不开。打开后只读日历，参会人的名字会作为词表发给识别服务。
- 每天检查新版时，只向 GitHub 查最新的版本号，不发送会议内容和设置。跟打开网页一样，GitHub 能看到你的 IP 地址。可以在「设置… → 通用」里关掉。
- 发到群里的内容只有纪要和待办，每次都要你点了并确认。机器人地址存在钥匙串里。
- 录音、转写、状态和存档都保存在本地，文件内容未由本应用加密。选择同步目录会受到系统或云盘同步规则影响。分享源码前检查隐藏文件、截图和压缩包。
- 会后整理会校验音轨数量和时长。全部成功后，仅将应用自己管理的临时录音移到废纸篓。可启用 `keep_raw` 保留。缺失翻译或纪要时保留原始录音和已生成的文件，恢复网络后可在菜单里「重新整理没整理完的会议」。

## macOS 配置

默认用户数据目录为 `~/Library/Application Support/Hearlate`，下文称为数据目录。多数选项在「设置…」里就能改。也可以直接改该目录中的 `config.json`，改完重新启动。完整默认值见 [defaults.json](meeting_translate/defaults.json)，Swift 和 Python 共用这一份。配置无效会阻止开始会议，避免使用意外的识别方式。

| 配置项 | 含义 |
| --- | --- |
| `language`、`target_language` | 会议语言和译文语言。会议语言填 `auto` 或 [languages.json](meeting_translate/languages.json) 里的编号，全新安装默认译成 `zh-Hans`，第一次打开时换了界面语言的，跟着换 |
| `live_asr`、`final_asr` | 实时和会后识别用哪家，默认 `xai`。可填的值见[选择服务](docs/services.md) |
| `chat_provider` | 翻译和纪要用哪家，留空为 DeepSeek |
| `live_model`、`final_model`、`summary_model` | 实时翻译、全文翻译和纪要模型，留空用默认的 |
| `chat_base_url`、`stt_base_url` | 自定义服务地址，只接受 HTTPS，本机地址除外。密钥和内容会发给该地址 |
| `keychain_service`、`chat_key_service` | 两个钥匙串服务名称，只填写名称。一般留空 |
| `meeting_context`、`vocabulary` | 可选会议背景和通用词表，用逗号分隔词条 |
| `customer_glossaries` | 词库名到词条字符串的映射。开始会议时可自动匹配、手动选择或只用通用词库 |
| `detect_meetings` | 会议应用在用麦克风时问要不要录 |
| `check_updates` | 每天向 GitHub 查一次有没有新版，有就提醒，默认打开 |
| `record_hotkey`、`mark_hotkey` | 开始和结束录音、标重点的全局快捷键，例如 `control+option+M`。留空为不设 |
| `use_calendar` | 从日历填会议名称和参会人，默认不开 |
| `caption_size`、`caption_opacity` | 字幕字号和背景深浅 |
| `caption_original`、`caption_highlight`、`compact` | 显示原文、标出数字和日期、精简模式 |
| `echo_reduction`、`diarize` | 会后回声抑制和区分发言人。降噪只处理识别副本 |
| `whisper_model`、`model_cache` | 本机模型标识或绝对目录、模型缓存目录 |
| `python` | 留空时用应用自带的 Python。填自己的解释器时，要自行装好 [requirements.txt](requirements.txt) 和 [requirements-local.txt](requirements-local.txt) 里的依赖 |
| `output_dir`、`trash_dir`、`keep_raw` | 存档目录、废纸篓目录和原始录音保留开关 |

备用翻译服务、纪要模板、自动改错词、笔记文件夹等，见[选择服务](docs/services.md#相关配置)。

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
| `XAI_API_KEY`、`DEEPSEEK_API_KEY`（及各服务商的 `env` 变量） | 从命令行启动时提供密钥，优先于钥匙串。从访达打开的应用读不到 |
| `MEETING_KEYCHAIN` | 改用指定的钥匙串文件，供开发和测试使用 |
| `MEETING_SIGN_ID` | 构建时可选的本机签名身份。默认使用临时签名，重编后系统可能再次要求录音权限 |
| `MEETING_BUILD_CACHE` | 构建时存放 Python 安装包的目录，默认为 `~/Library/Caches/Hearlate-build` |

已经有 MLX Whisper 模型时，先把 `whisper_model` 设为模型目录的绝对路径，再安装本机识别，就不会重新下载模型。

### 故障排查

- **打不开，提示无法验证**　按[安装步骤](#安装-macos-版)第 3 步放行。看不到「仍要打开」时，先双击一次应用再回来看。
- **看不到字幕**　在主窗口「开始会议」里看「开会前检查」，用「试音」确认能听到电脑里的声音，再核对会议语言。换过服务的，到「设置… → 服务」点「测试」。
- **提示声音没存下来**　磁盘满了或写不进去。腾出空间后会自动接着录，没存下来的那段是静音，补不回来。
- **提示麦克风没接上**　会自动重连。一直连不上时，在「系统设置 → 声音 → 输入」里换一个麦克风。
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
| `HTTP 400` | 密钥无效（如 xAI），或模型名、参数有误 |
| `HTTP 401` | 密钥无效（如 DeepSeek 或其他服务） |
| `HTTP 402` | 账号余额不足 |
| `HTTP 403` | 账号没有权限 |
| `HTTP 429` | 请求太频繁，或额度已用完 |
| `HTTP 5xx` | 服务端故障，稍后重新整理 |
| `URLError`、`TimeoutError`、`NSURLErrorDomain` | 网络不通或超时。后面带 HTTP 错误码时，以错误码为准 |

## Windows

<img src="docs/windows-home.png" width="420" alt="Windows 主界面">

下载并运行 [Windows x64 安装包](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/Hearlate-1.0.8-Windows-x64.exe)。它会安装到当前用户目录，无需单独安装 Node.js。安装包没有代码签名，系统可能提示未知发布者。请核对下载来源和 [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.8/SHA256SUMS.txt)。

从源码运行需要 Node.js 22 和 npm。打开 PowerShell，在项目根目录运行下列命令。

```powershell
Set-Location windows
npm ci
npm start
```

Windows 标准方案用一把 **xAI Grok** 密钥完成识别、翻译和纪要，也可以继续使用 **DeepSeek** 翻译和写纪要。程序通过 Electron 的 `safeStorage` 保存密钥，系统加密不可用时会拒绝保存。可从「管理密钥」更换或移除。录音需要系统播放设备正常工作，麦克风可选。系统可能显示屏幕共享提示，应用只保存音频。

默认应用数据在 `%APPDATA%\Hearlate`，会议记录在当前用户「文档」下的 `Hearlate`。可分别用环境变量 `MEETING_HOME`、`MEETING_OUTPUT_DIR` 指定绝对目录。Windows 使用独立代码，不读取 macOS 的 JSON 配置，也没有本机 Whisper 后备。

## 开发与测试

欢迎提问题和改进，先看[贡献指南](CONTRIBUTING.md)与[行为准则](CODE_OF_CONDUCT.md)，也可以在 [Discussions](https://github.com/inkharbor7665/Hearlate/discussions) 交流使用场景。安全问题按[安全说明](SECURITY.md)私下报告。版本变化见[更新日志](CHANGELOG.md)。推送到 `main` 或提 PR 时会自动运行下面的测试。

- `./build.sh` 或 `./build.sh --dry` 只在新建的临时目录编译、签名、校验，最后输出应用路径。不会安装或启动。这样构建的应用不含 Python，加上 `--with-runtime` 才是完整应用。
- `bash tests/run.sh` 在 macOS 桌面会话运行 Swift 与 Python 离线测试，只需要 Xcode 命令行工具。本机没有带 NumPy 的 Python 时，会下载发布版用的那一份。测试使用临时数据目录、临时钥匙串、合成输入和模拟服务，无需密钥或模型。
- `./package.sh` 生成 macOS 的 DMG，放在 `dist/`。
- 推送 `v` 加版本号的标签后，自动构建 macOS 和 Windows 安装包、离线示例包及 SHA-256 清单并创建发布草稿，检查后手动发布。标签要和版本号、[更新日志](CHANGELOG.md)里的版本一致。
- `bash tests/preview.sh` 在临时目录把字幕窗、设置等界面画成图片。`docs/` 里的 macOS 截图就是这样生成的，内容是虚构的。默认画中文界面，英文界面加 `en`，英文版截图的文件名带 `.en`。
- 在 `windows/` 安装依赖后运行 `npm test`。运行 `npm run dist` 生成 Windows 安装包。界面测试需要 Google Chrome，Electron 测试需要桌面会话。测试覆盖密钥存取逻辑、音频缓冲、字幕、失败重试、回听页和进程通信。
- 已安装 Ruff 时可运行 `ruff check .` 和 `ruff format --check .`。

| 源码 | 职责 |
| --- | --- |
| `MeetingTranslate.swift`、`Configuration.swift` | 启动、录音、会议的开始和结束、配置 |
| `windows/review/` | 两端共用的离线示例和商务核对页面 |
| `UI/` | Mac 界面包括字幕窗、主窗口、设置、菜单栏。颜色和通用控件在 `Theme.swift` |
| `Services.swift`、`Settings.swift` | 可选的服务商、密钥存取、安装可选的本机识别 |
| `LiveSpeech.swift`、`LiveWorker.swift`、`LiveRouting.swift`、`LiveTranslate.swift` | 实时识别的云端连接和本机进程、断线补听、实时翻译 |
| `Privacy.swift` | 发给翻译服务前遮住号码 |
| `Updates.swift` | 每天检查有没有新版 |
| `Sentences.swift`、`Glossary.swift`、`MeetingNotes.swift` | 断句、词表合并、随手记和标重点 |
| `CaptionWatch.swift`、`RecordingWatch.swift`、`AudioClip.swift` | 发现一直没认出字、录音没存下来或麦克风断了、截一段录音 |
| `MeetingDetector.swift`、`MeetingCalendar.swift`、`TodoReminders.swift`、`HotKey.swift` | 发现会议应用、读日历、放进提醒事项、全局快捷键 |
| `system-speech/` | 调用 Mac 自带识别的小程序 |
| `runtime.sh`、`package.sh`、`install_local.py` | 准备随应用打包的 Python，生成 DMG，安装本机识别 |
| `hearlate.py`、`live_worker.py`、`finalize.py` | Swift 启动的三个命令行入口 |
| `meeting_translate/config.py`、`defaults.json`、`providers.json` | 路径解析、默认值、配置校验、服务商列表 |
| `audio.py`、`speech.py`、`cloud.py`、`local.py`、`system.py`、`live.py` | 音频分段，云端、Whisper 和系统自带识别，实时工作进程 |
| `transcription.py`、`quality.py`、`translation.py` | 分段重试、去重与校验、翻译和纪要 |
| `pipeline.py`、`archive.py`、`playback.py`、`exports.py` | 会后任务、状态恢复、文件生成和存档验证、导出 |
| `library.py`、`assistant.py`、`todos.py`、`notes.py`、`push.py`、`mcp.py` | 会议列表和搜索、提问和起草、待办、笔记、发到群里、MCP 服务 |
| `windows/` | 独立的 Electron 客户端和测试 |

## 许可证

项目源码采用 [MIT 许可证](LICENSE)。第三方组件、模型及云服务按各自条款使用。
