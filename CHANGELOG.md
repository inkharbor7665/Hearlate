# 更新日志

记录用户能感觉到的变化。版本号由 macOS 和 Windows 两个客户端共用。

## 未发布

### 简体中文

- **快速连接改为推荐阿里云百炼和 OpenAI**，Mac 和 Windows 一致。阿里云百炼估算花费最低，说完一句出一句；OpenAI 边说边出字。新安装默认选阿里云百炼，已经在用的服务商和密钥不变。
- **新增[选服务商和花费指引](docs/choose-service.md)**，列出各家开 1 小时会大概花多少钱。
- **新增[反馈表](https://inkharbor7665.github.io/Hearlate/#feedback)**，不用注册 GitHub。
- **Mistral 识别模型填 Voxtral Transcribe 3 或 3.1 时**，词表里由几个词组成的名称改为按原样发送，不再用下划线连起来。默认模型不变。

### English

- **Quick Connect now recommends Alibaba Cloud Model Studio and OpenAI** on Mac and Windows. Alibaba Cloud Model Studio has the lowest estimated cost and shows captions sentence by sentence. OpenAI shows words as people speak. New installs start with Alibaba Cloud Model Studio. Providers and keys you already use stay the same.
- **A new [guide to providers and costs](docs/choose-service.en.md)** estimates what a one-hour call costs with each one.
- **A new [feedback form](https://inkharbor7665.github.io/Hearlate/#feedback)** works without a GitHub account.
- **If you set the Mistral speech model to Voxtral Transcribe 3 or 3.1**, vocabulary names made up of several words now keep their spaces instead of being joined with underscores. The default model stays the same.

### Español

- **La conexión rápida ahora recomienda Alibaba Cloud Model Studio y OpenAI** en Mac y Windows. Alibaba Cloud Model Studio tiene el menor coste estimado y muestra los subtítulos frase a frase. OpenAI muestra las palabras mientras se habla. Las instalaciones nuevas empiezan con Alibaba Cloud Model Studio. Los proveedores y claves que ya usas no cambian.
- **Nueva [guía de proveedores y costes](docs/choose-service.en.md)**, en inglés, con el coste estimado de una reunión de una hora.
- **Nuevo [formulario de comentarios](https://inkharbor7665.github.io/Hearlate/#feedback)**, sin necesidad de cuenta de GitHub.
- **Si eliges Voxtral Transcribe 3 o 3.1 como modelo de voz de Mistral**, los nombres de varias palabras del vocabulario conservan los espacios, en lugar de unirse con guiones bajos. El modelo predeterminado no cambia.

### Português (BR)

- **A conexão rápida agora recomenda Alibaba Cloud Model Studio e OpenAI** no Mac e no Windows. A Alibaba Cloud Model Studio tem o menor custo estimado e mostra as legendas frase por frase. A OpenAI mostra as palavras durante a fala. Novas instalações começam com a Alibaba Cloud Model Studio. Os provedores e as chaves que você já usa não mudam.
- **Novo [guia de provedores e custos](docs/choose-service.en.md)**, em inglês, com o custo estimado de uma reunião de uma hora.
- **Novo [formulário de feedback](https://inkharbor7665.github.io/Hearlate/#feedback)**, sem precisar de conta no GitHub.
- **Se você definir o Voxtral Transcribe 3 ou 3.1 como modelo de voz da Mistral**, os nomes com várias palavras do vocabulário mantêm os espaços, em vez de serem unidos com sublinhados. O modelo padrão não muda.

## 1.0.10（2026-12-31）

### 简体中文

- **Windows 快速连接**与 Mac 一致，可选 xAI Grok、OpenAI、Google Gemini、阿里云百炼、Groq 或 Mistral。
- **Windows 界面**补全英语、西班牙语和巴西葡萄牙语，提示、报错、发到群里的纪要和商务核对页也会跟随界面语言。
- **Windows 会中麦克风断开**后自动重连，录音不中断，断开的时段记为录音缺失。
- **Windows 更换服务**时，密钥和配置一起切换，保存失败会恢复原来的设置。

[安装与使用](https://github.com/inkharbor7665/Hearlate/blob/v1.0.10/README.md) · Mac 需 Apple 芯片和 macOS 14.4+，应用未经 Apple 公证。Windows x64 安装包未签名。请核对 SHA256SUMS.txt。

### English

- **Windows Quick Connect** now matches the Mac: choose xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq or Mistral.
- **The Windows interface** is fully translated into English, Spanish and Brazilian Portuguese, including messages, errors, minutes sent to group chats and the business review page.
- **If the microphone drops out during a call on Windows**, Hearlate reconnects it while recording continues. The gap is marked as missing audio.
- **When you change providers on Windows**, the key and settings switch together. If saving fails, your previous setup is restored.

[Installation and guide](https://github.com/inkharbor7665/Hearlate/blob/v1.0.10/README.en.md) · Apple Silicon, macOS 14.4+ (not notarized) or Windows x64 (unsigned installer). Check SHA256SUMS.txt.

### Español

- **La conexión rápida en Windows** ya es igual que en Mac: elige xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq o Mistral.
- **La interfaz de Windows** está traducida por completo al inglés, español y portugués de Brasil, incluidos avisos, errores, actas enviadas a grupos y la página de revisión comercial.
- **Si el micrófono se desconecta durante una reunión en Windows**, Hearlate lo vuelve a conectar sin detener la grabación. El tramo queda marcado como audio faltante.
- **Al cambiar de proveedor en Windows**, la clave y la configuración cambian a la vez. Si no se pueden guardar, se restaura la configuración anterior.

[Instalación y guía](https://github.com/inkharbor7665/Hearlate/blob/v1.0.10/README.es.md) · Mac con chip de Apple y macOS 14.4 o posterior (sin notarización) o Windows x64 (instalador sin firma). Comprueba SHA256SUMS.txt.

### Português (BR)

- **A conexão rápida no Windows** agora é igual à do Mac: escolha xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq ou Mistral.
- **A interface do Windows** está totalmente traduzida para inglês, espanhol e português do Brasil, incluindo avisos, erros, atas enviadas a grupos e a página de revisão comercial.
- **Se o microfone cair durante uma reunião no Windows**, o Hearlate o reconecta sem parar a gravação. O trecho fica marcado como áudio ausente.
- **Ao trocar de provedor no Windows**, a chave e a configuração mudam juntas. Se não for possível salvar, a configuração anterior é restaurada.

[Instalação e guia](https://github.com/inkharbor7665/Hearlate/blob/v1.0.10/README.pt-BR.md) · Mac com chip da Apple e macOS 14.4 ou posterior (sem notarização) ou Windows x64 (instalador sem assinatura). Confira SHA256SUMS.txt.

## 1.0.9（2026-12-30）

### 简体中文

- **Mac 快速连接**可选 xAI Grok、OpenAI、Google Gemini、阿里云百炼、Groq 或 Mistral。用同一家的一把密钥完成识别、翻译和纪要。
- **Windows 会中**可分别选择识别和翻译服务，查看实时纪要、校准字幕、纠正术语、记笔记和使用会中帮手。快速连接仍用 xAI Grok。新增英语、西班牙语和巴西葡萄牙语界面选项，部分文字仍显示中文。
- **Windows 会后**可在会议库搜索、跨场提问、套用纪要模板、起草跟进邮件和管理待办。支持导入音视频、导出 Word、字幕和 Markdown、同步笔记、发送纪要到群聊，以及将旧录音移到回收站。
- Windows 默认开启实时纪要、字幕校准和 AI 术语纠错，可能增加服务费用。每日检查 GitHub 更新也默认开启。均可在设置中关闭。

[安装与使用](https://github.com/inkharbor7665/Hearlate/blob/v1.0.9/README.md) · Mac 需 Apple 芯片和 macOS 14.4+，应用未经 Apple 公证。Windows x64 安装包未签名。请核对 SHA256SUMS.txt。

### English

- **Mac Quick Connect** now accepts one key from xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq or Mistral for speech recognition, translation and minutes.
- **During a call on Windows**, choose speech and translation providers independently, follow live minutes, refine captions, correct terms, take notes and ask for help. Quick Connect still uses xAI Grok. Choose Chinese, English, Spanish or Brazilian Portuguese. Some labels remain in Chinese.
- **After a call on Windows**, search and ask questions across meetings, apply minutes templates, draft follow-ups and track tasks. Import audio or video, export Word documents, subtitles and Markdown, sync notes, send minutes to group chats or move old recordings to the Recycle Bin.
- Windows enables live minutes, caption refinement and AI term correction by default. These can increase provider charges. Daily GitHub update checks are also on by default. Disable any of these in Settings.

[Installation and guide](https://github.com/inkharbor7665/Hearlate/blob/v1.0.9/README.en.md) · Apple Silicon, macOS 14.4+ (not notarized) or Windows x64 (unsigned installer). Check SHA256SUMS.txt.

### Español

- **Conexión rápida en Mac** admite una sola clave de xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq o Mistral para el reconocimiento de voz, la traducción y las actas.
- **Durante la reunión en Windows**, elige por separado los servicios de voz y traducción. Consulta el acta en vivo, revisa los subtítulos, corrige términos, toma notas y pide ayuda. La conexión rápida sigue usando xAI Grok. La interfaz admite chino, inglés, español y portugués de Brasil. Algunos textos siguen en chino.
- **Después de la reunión en Windows**, busca y haz preguntas sobre varias reuniones, aplica plantillas, redacta correos y gestiona tareas. Importa audio o vídeo, exporta a Word, subtítulos y Markdown, sincroniza notas, envía actas a grupos o mueve grabaciones a la papelera.
- En Windows, el acta en vivo, la revisión de subtítulos y la corrección de términos con IA están activadas por defecto y pueden aumentar el coste. También se buscan actualizaciones a diario en GitHub. Puedes desactivar cada opción en Ajustes.

[Instalación y guía](https://github.com/inkharbor7665/Hearlate/blob/v1.0.9/README.es.md) · Mac con chip de Apple y macOS 14.4 o posterior (sin notarización) o Windows x64 (instalador sin firma). Comprueba SHA256SUMS.txt.

### Português (BR)

- **Conexão rápida no Mac** aceita uma única chave da xAI Grok, OpenAI, Google Gemini, Alibaba Cloud Model Studio, Groq ou Mistral para reconhecimento de voz, tradução e atas.
- **Durante a reunião no Windows**, escolha serviços de voz e tradução separadamente. Acompanhe a ata ao vivo, revise legendas, corrija termos, faça anotações e peça ajuda. A conexão rápida continua usando xAI Grok. A interface oferece chinês, inglês, espanhol e português do Brasil. Alguns textos continuam em chinês.
- **Depois da reunião no Windows**, pesquise e faça perguntas sobre várias reuniões, use modelos de ata, redija e-mails e acompanhe tarefas. Importe áudio ou vídeo, exporte para Word, legendas e Markdown, sincronize notas, envie atas para grupos ou mova gravações antigas para a Lixeira.
- No Windows, a ata ao vivo, a revisão das legendas e a correção de termos por IA vêm ativadas e podem aumentar os custos. A verificação diária de atualizações no GitHub também vem ativada. Você pode desativar cada opção nas configurações.

[Instalação e guia](https://github.com/inkharbor7665/Hearlate/blob/v1.0.9/README.pt-BR.md) · Mac com chip da Apple e macOS 14.4 ou posterior (sem notarização) ou Windows x64 (instalador sem assinatura). Confira SHA256SUMS.txt.

## 1.0.8（2026-12-29）

### English

- On Mac, live minutes keep a running summary, topics, decisions and tasks during the meeting. Requires a translation service.
- On Mac, finalized captions are refined in the background using context. A change that alters a number, amount or date is discarded.
- On Mac, misheard names and terms are corrected using your glossary. Ordinary words and plurals are left alone, and only high-confidence fixes carry into the final record.
- The three features above are on by default and make extra calls to your translation service, which may cost more. Turn them off in Settings.
- Use the eye icon on the floating caption window to hide it without stopping the recording on Mac and Windows.
- On Mac and Windows, you can ask the system to hide Hearlate windows during screen sharing. Newer macOS versions and some meeting apps ignore this, so test before relying on it.

### 简体中文

- Mac 开会时自动更新实时纪要：摘要、议题、结论和待办。需要配置翻译服务。
- Mac 在后台结合上下文校准刚定稿的字幕。数字、金额或日期有变动的修改不采用。
- Mac 按词库纠正认错的人名和术语。普通单词和单复数不动，把握大的改法才同步到会后记录。
- 以上三项默认打开，会多调用翻译服务，可能增加费用，可在设置里关掉。
- Mac 和 Windows 的悬浮字幕窗新增常驻隐藏按钮。点一下就能收起字幕，录音继续。
- Mac 和 Windows 可以请求系统在屏幕共享时隐藏 Hearlate 窗口。较新的 macOS 和一些会议软件不理会，用之前请先试。

## 1.0.7（2026-12-28）

### English

- New Mac installations start in Simplified Chinese. Pick another interface and translation language on the first screen. Existing settings are preserved.
- On supported Macs running macOS 26 or later, start without a key using Apple speech recognition and translation. Optional alternatives include local Hy-MT and Google (sends text online). Free mode never falls back to a paid service. Copy the transcript for AI minutes.
- On Mac and Windows, connect one xAI Grok key for recognition, translation and minutes. The standard setup checks the key before saving. Other providers remain available in advanced settings.

### 简体中文

- Mac 新安装默认中文界面和中文译文，第一次打开可直接换语言。升级保留已有设置。
- 支持的 macOS 26 及以上设备默认免费使用。用系统语音识别和 Apple 翻译，也可选本机 Hy-MT 或联网发送文字的 Google 翻译。免费模式不会自动调用付费服务，可复制全文交给 AI 写纪要。
- Mac 和 Windows 自带 API 的标准方案只需一把 xAI Grok 密钥，验证通过后保存，识别、翻译和纪要共用。高级设置仍可自选服务。

## 1.0.6（未发布）

发布前检查发现模拟翻译的测试程序会在应用包内写入缓存。1.0.7 修复了测试程序，并将签名回归检查加入主分支。

## 1.0.5（2026-12-28）

### English

Version 1.0.5 is newer than 1.4.0, despite the lower number.

Hearlate for Mac now tells you when a new version is out, keeps speech that post-meeting processing used to drop, and names meeting files in your interface language. [Try the interactive demo](https://inkharbor7665.github.io/Hearlate/?lang=en) without an account, API key or recording permissions.

- Post-meeting processing no longer drops real speech. Any sentence that mentioned a web address, an email address, "subtítulos" or "thanks for watching" used to be removed as noise. Now a line is removed only when all of it is a stock video credit. A lone web address or credit is marked as unclear so you can listen to it. If the recording is still there, transcribing an older meeting again may recover missing lines.
- Number checks understand more ways of saying a figure: `48.5k`, `2 million`, `mil millones`, `4.85 万`, number words in English, Spanish, Portuguese and Chinese, Chinese discounts, half price, a dozen, and two weeks versus 14 days. Correct translations raise fewer false warnings, and "cinco por cento" translated as half price is flagged. `dólares` is recognized too. Small numbers written as words on both sides without a unit, such as "three signatures", are still not checked.
- Hearlate for Mac checks GitHub once a day and shows a notice in the main window and menu when a new version is out. It never downloads or installs anything itself. You can dismiss a version or turn the check off under **Settings → General**.
- File names in Mac meeting folders follow the interface language, for example `Minutes.docx`, `Transcript.txt` and `Recording.m4a`. Existing meetings keep their current names. Releases published before this one, including 1.4.0, cannot read meetings saved with the new non-Chinese names.

**Installation** — Download the DMG for Apple Silicon (macOS 14.4+) or the Windows x64 installer. The Windows desktop interface remains in Chinese. The Mac app is not notarized and the Windows installer is unsigned. See the [installation guide](https://github.com/inkharbor7665/Hearlate/blob/v1.0.5/README.md#install-on-macos) and verify downloads against `SHA256SUMS.txt`.

[Español](https://github.com/inkharbor7665/Hearlate/blob/v1.0.5/README.es.md) · [Português (BR)](https://github.com/inkharbor7665/Hearlate/blob/v1.0.5/README.pt-BR.md) · [简体中文](https://github.com/inkharbor7665/Hearlate/blob/v1.0.5/README.zh-CN.md)

### 简体中文

1.0.5 是 1.4.0 之后的新版本，只是版本号比它小。

Mac 版适用于 Apple 芯片和 macOS 14.4 以上版本，尚未做 Apple 公证。Windows x64 安装包未签名，客户端界面仍为中文。请核对 `SHA256SUMS.txt` 后安装。

- Mac 每天向 GitHub 查一次有没有新版，有的话在主窗口和菜单里提醒，不会自动下载或安装。可以不再提醒某个版本，也可以在「设置… → 通用」里关掉检查。
- 会议文件夹里的文件名跟随界面语言，比如英文界面是 `Minutes.docx`、`Transcript.txt`、`Recording.m4a`。已有的会议保留原来的文件名。用非中文文件名存的会议，在这一版之前发布的版本（包括 1.4.0）读不了。
- 修复会后整理丢句：句子里提到网址、邮箱、「字幕」或 `thanks for watching`，整句会被当成杂音删掉。现在只有整句都是片尾话才删，只有一个网址或一句署名的标成「听不清」，可以点时间回听。以前的会议只要录音还在，重新识别就有机会找回。
- 数字核对认得更多说法：`4.85 万`、`48.5k`、`2 million`、`mil millones`，英语、西语、葡语和中文的数词，几折和几成，半价，一打，以及两周和 14 天。译对的少误报，`cinco por cento` 译成「打五折」会提醒。
- 数字核对认得西语和葡语的 `dólares`。两边都用文字写、又不带单位的小数目（比如 `three signatures` 和「六个签名」）仍然不核对。

## 1.4.0（2026-12-27）

### English

Hearlate for Mac now follows your system language. Choose English, Spanish, Brazilian Portuguese or Simplified Chinese under **Settings → General**. [Try the interactive demo](https://inkharbor7665.github.io/Hearlate/?lang=en) without an account, API key or recording permissions.

- See warnings for a disconnected microphone or a full disk. Recording resumes when possible. **Missing audio** lists gaps by track and lets you listen from two seconds before each gap. Audio lost during an interruption cannot be recovered.
- Review dates, units and prices across languages. The checks now recognize more decimal and thousands separators. Always confirm important terms against the original audio.
- Scroll long meeting lists without covering the import button. Older text archives retain colons in speaker names.

**Installation** — Download the DMG for Apple Silicon (macOS 14.4+) or the Windows x64 installer. The Windows desktop interface remains in Chinese. The Mac app is not notarized and the Windows installer is unsigned. See the [installation guide](https://github.com/inkharbor7665/Hearlate/blob/v1.4.0/README.md#install-on-macos) and verify downloads against `SHA256SUMS.txt`.

[Español](https://github.com/inkharbor7665/Hearlate/blob/v1.4.0/README.es.md) · [Português (BR)](https://github.com/inkharbor7665/Hearlate/blob/v1.4.0/README.pt-BR.md) · [简体中文](https://github.com/inkharbor7665/Hearlate/blob/v1.4.0/README.zh-CN.md)

### 简体中文

Mac 版适用于 Apple 芯片和 macOS 14.4 以上版本，尚未做 Apple 公证。Windows x64 安装包未签名，客户端界面仍为中文。请核对 `SHA256SUMS.txt` 后安装。可先用四语离线示例体验，无需密钥或录音权限。

- Mac 会后标出麦克风和电脑声音缺失的时段。点开「录音缺失」可从中断前两秒回听。Word、全文、Markdown 和回听网页也标明这些时段。重新识别后保留标记。中断时丢失的声音无法恢复。
- 长会议列表和搜索结果可以滚动到最后一行，「导入录音」和设置按钮固定在下方。
- 修复旧版纯文本存档中发言人名字带半角冒号时丢行或读错名字的问题。
- 示例页支持英语、西班牙语、葡萄牙语和中文四种界面，对话原文可选英、西、葡，默认语言跟随系统或浏览器。
- Mac 应用界面支持英语、西班牙语、巴西葡萄牙语和简体中文，默认跟随系统，可在「设置 → 通用」里换。第一次使用时，译文语言跟界面语言一致；以前用过的不变。
- 整理进度、报错、Word 纪要、会议回听页、各种导出和 MCP 返回的文字，也跟随界面语言。会议文件夹里的文件名仍是中文。
- 数字核对认得英语、西语、葡语之间不同的千位写法（`48,500` 和 `48.500`），也认得单独的 `$`，减少金额误报。分隔符有歧义时仍需回听确认。
- 项目首页改为英文，新增西班牙语、葡萄牙语说明，中文说明移到 `README.zh-CN.md`。首页截图换成英文界面。
- 字幕和纪要里的数字，英语、西语、葡语也会连单位和月份一起标出，比如 `12 tons`、`March 15`、`15 de marzo`。
- 新增 GitHub Pages 在线体验部署流程。补充开源行为准则（`CODE_OF_CONDUCT.md`）。
- Mac 录音时磁盘写满，应用不再直接退出。字幕照常显示，腾出空间后接着录，没存下来的那段补成静音，后面的时间不会错位。空间不足 500 MB 时会提前提醒。
- Mac 开会时麦克风没接上、中途断开或一直没声音，字幕窗会提醒，并自动重连。以前只记在日志里，换耳机后可能一直没录上自己的声音。

## 1.3.0（2026-12-26）

**首次下载**　Apple 芯片 Mac 需要 macOS 14.4 或更新版本。DMG 尚未公证，首次打开请看[安装步骤](https://github.com/inkharbor7665/Hearlate/blob/v1.3.0/README.md#安装-macos-版)。Windows x64 安装包未签名，系统可能提示未知发布者。请从本页下载并按 `SHA256SUMS.txt` 核对。

**免安装体验**　解压 `Hearlate-1.3.0-Demo.zip`，打开 `index.html`。查看两场虚构的葡语报价、双语字幕、纪要和待办，无需密钥或录音权限。可用本机语音时会朗读示例。

- 两端新增「商务核对」。并排查看两次报价、付款条件、交期和承诺，可搜索、勾选待办，从时间点回听。Windows 也可以为不同客户保存词库。
- 比较数字时关联币种和单位，识别常见的葡语、英语和西语日期、重量换算和计价单位，提醒复核可能错配的运费、总价、预付款等。
- Mac 分开提示实时与会后识别的录音去向。本次录制选择本机会后识别后，改用云端整理待处理的录音需要确认。
- Mac 单语导出不再附带另一种语言或私人笔记。缺译时标记待补。修复插话造成的字幕时间倒序，MCP 长会议支持按段续读。

- macOS 界面重做：新的主窗口可以看、搜、问全部会议，设置不用再改 config.json。字幕窗、开会前检查和图标也换了新的。
- macOS 提供可直接下载的 DMG，自带 Python，不再需要 Homebrew、Python 和 FFmpeg。
- 在设置里填写、测试、更换和移除密钥，不用再敲命令。
- 本机识别改为可选，在设置里一键安装。没装时断线会自动重连，录音不受影响。
- 会后整理中途失败时，重新整理只补没认完的部分，不重复上传已经认好的录音。
- 从源码安装只需要 Xcode 命令行工具。`install.sh` 去掉了 `--offline`，新增 `--with-local`。配置里的 `ffmpeg`、`ffprobe` 不再使用。用旧版装过的，把 `python` 改成空字符串就会换用自带的 Python。
- 发现会议应用在用麦克风时，会问要不要录音，点了才录。可以设全局快捷键来开始和结束录音、标重点。
- 可以从日历填会议名称和参会人，默认不开。
- macOS 识别服务不再只有 xAI，新增 OpenAI、Deepgram、ElevenLabs、AssemblyAI、Soniox、Gemini、阿里云百炼、Groq、Mistral、硅基流动和自定义地址。翻译和纪要可以选 15 种服务，包括 Claude、Gemini、通义千问、智谱、Kimi，以及在本机运行的 Ollama、LM Studio。见[选择服务](docs/services.md)。
- macOS 26 以上可以用系统自带的语音识别：不用密钥，声音不离开电脑，也不用下载 2 GB 的模型。没装 Whisper 时，断线会自动换成它。
- 一路声音里大半没认出字时，会在会议上写明，不再悄悄留空。用 Mac 自带识别时，对方换了语言，字幕会自动跟着换，只要那种语言的语音包已经下载。
- 会议语言选错时，字幕窗会提醒。开着会也能换语言，最近没认出来的一段会重听，录音不受影响。
- 翻译和纪要可以设备用服务商，主服务失败时自动顶上。
- 可以在发给翻译服务前遮住手机号、邮箱、身份证号和银行卡号，译文和纪要里照常显示。默认关，见[选择服务](docs/services.md#遮住号码)。
- 译文不再限于简体中文，可以选其他语言。
- 会后可以区分对方的不同发言人，并改成真名。
- 纪要有 9 种模板，也可以自己加。没填会议名时按纪要自动起名。
- 可以导入已有的录音和视频，一次能导入多个文件或整个文件夹，导出字幕、Markdown、表格等 6 种格式。
- 整理好的 Markdown 可以自动放一份到笔记文件夹，比如 Obsidian 的库。
- 纪要里的待办带方框，可以在一张清单里看各场会议没做完的事，做完就勾掉，也可以放进 Mac 的「提醒事项」。
- 可以把纪要发到飞书、钉钉、企业微信、Slack 群，或者自己的服务。只有点了才发。
- 可以搜索全部会议，针对一场或全部会议提问，把最近几场合成一份汇总。答案标出处，对不上原文的会注明。
- 开会时可以让它说说刚才讲了什么、帮忙想怎么接话、把想说的话翻成对方的语言。
- 开会时可以随手记几句、标重点，会后并进纪要，这些地方写得更细。原话另存在「我的笔记」一节，点时间能听到当时说的。
- 每场会议显示各人说了多久。
- 支持线下会议：几个人围着一台电脑开会时，用麦克风出字幕，会后区分发言人（要用支持区分发言人的识别服务）。
- 长会议可以按话题分段，列出目录，点了就跳过去。
- 可以从录音里截一段导出来，发给别人听。
- 可以查看录音占了多少空间，把旧录音移到废纸篓，文字和纪要留着。
- 可以按纪要起草给对方的跟进邮件，或给同事的情况说明。草稿里有、记录里没有的数字会提醒核对。只起草，不发送。
- 开会前可以看一页提醒：以前跟这个人或这件事有关的会谈到哪、双方还欠着什么。
- 可以从会议里挑出人名、产品名等专有名词，勾选后加进词库，以后少认错。
- 可以按自我介绍猜发言人叫什么，给出依据，确认后才改名。
- 认错的词可以一次改完，并让以后的会议也自动改。
- 可以用存档的录音重新识别。每场会议记下用了多少识别时长和 token。
- 新增命令行和供 AI 工具查会议记录的只读 MCP 服务，见[命令行说明](docs/command-line.md)。
- 本机识别的字幕早出约两秒。词库为空时，不再认出多余的标点和重复的字。
- 新增英文说明 [README.en.md](README.en.md)、[贡献指南](CONTRIBUTING.md)和[安全说明](SECURITY.md)。
- 推送到 `main` 或提 PR 时，自动运行 macOS、Windows 测试和代码检查。

## 1.2.3（2026-12-25）

首个开源版本，以源码形式提供，没有安装包。

- macOS 菜单栏应用：实时中文字幕、精简字幕窗、字幕回看、客户词库，断线时可切换到本机 Whisper。
- 会后整理：双语全文、中文纪要、可点时间回听的网页，失败后可重新整理。
- 独立的 Windows 客户端，当时版本号为 1.2.0。
