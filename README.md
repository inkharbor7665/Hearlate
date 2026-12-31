# Hearlate · 多语言 AI 会议助手

**简体中文** · [English](README.en.md) · [Español](README.es.md) · [Português (BR)](README.pt-BR.md)

[![Tests](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml/badge.svg)](https://github.com/inkharbor7665/Hearlate/actions/workflows/tests.yml) [![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE) [**v1.0.10**](https://github.com/inkharbor7665/Hearlate/releases/tag/v1.0.10)

**开会时看双语字幕和实时纪要，会后点时间回听每一笔报价。**

Hearlate 直接录制电脑播放的声音，可同时录下麦克风。无需机器人入会，录音和会议记录保存在本机。支持 macOS 和 Windows。

**[▶ 试一场双语谈判](https://inkharbor7665.github.io/Hearlate/demo/?lang=zh)**　·　[官网](https://inkharbor7665.github.io/Hearlate/)　·　[macOS · Apple Silicon](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-macOS-arm64.dmg)　·　[Windows · x64](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-Windows-x64.exe)

[离线示例包](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/Hearlate-1.0.10-Demo.zip) · [SHA-256](https://github.com/inkharbor7665/Hearlate/releases/download/v1.0.10/SHA256SUMS.txt) · [安装与使用指南](docs/guide.md)

![悬浮字幕窗，点击右上角图标可隐藏](docs/caption-full.png)

## 会前选词库，会中跟上讨论

选好客户词库和会议语言，把字幕窗放在视频旁。点击眼睛图标即可收起字幕，录音继续。错过一句，可以回看原文，或让会中帮手解释刚才的讨论。

**实时纪要**随发言更新议题、结论和待办。字幕校准会结合上下文复核译文，AI 纠错会参考词库修正人名和术语。

![Mac 并排显示原文、译文、实时议题和待办](docs/live.png)

## 48,500 美元，含运费吗？

[打开两场虚构谈判](https://inkharbor7665.github.io/Hearlate/demo/?lang=zh)，搜索「运费」，对照上次的 51,000 美元报价。点时间回听 Elena 的原话，再看「待办」里谁答应周五发合同。示例无需安装、密钥或录音权限。

[![比较两次报价和运费，点击打开示例](docs/review.png)](https://inkharbor7665.github.io/Hearlate/demo/?lang=zh)

## 会后查原话，跟进承诺

在会议库里问「哪次谈到 30% 预付款？」，回到对应记录核对。把未完成的事项汇总成清单，起草跟进邮件，或把纪要发到群里。两端都能导入音视频，导出 Word、字幕和 Markdown。

[Mac 会议库](docs/main-window.png) · [精简字幕](docs/caption-compact.png) · [Windows 快速连接](docs/windows-home.png)

## 选择平台

| 功能 | macOS | Windows |
| --- | --- | --- |
| 安装 | Apple 芯片，macOS 14.4 及以上，未经 Apple 公证 | x64，安装包未签名 |
| 快速连接 | 六选一，OpenAI、阿里云百炼、Google Gemini、xAI Grok、Groq、Mistral | 与 macOS 相同 |
| 自定义服务 | 识别与翻译可分别选择，支持本机识别 | 多家云端识别服务，可另选翻译和纪要服务 |
| 不用密钥 | 支持的 macOS 26 及以上设备可用 Apple 识别和翻译，免费模式不自动写纪要 | 可试用示例，真实会议需要配置识别服务 |
| 双声道录音 | M4A | WAV |

两端均可选择简体中文、英语、西班牙语或巴西葡萄牙语。

**用自己的密钥要花多少钱？** 开 1 小时会议估计 2 到 60 元，看选哪家。[怎么选，各家多少钱](docs/choose-service.md)

[安装 macOS 版](docs/guide.md#mac) · [安装 Windows 版](docs/guide.md#windows) · [Mac 服务商与数据流](docs/services.md)

## 数据流和隐私

**录音前请取得参会者同意。** 系统音频可能包含其他应用的声音。共享屏幕时，隐藏窗口的请求可能失效，请先测试。Hearlate 不额外加密本地会议文件。

使用云服务时，音频会交给识别服务，发言、词表和笔记等内容可能交给翻译服务。配置 AI 服务后，实时纪要、字幕校准和术语纠错默认开启，可能增加费用，可在设置中关闭。重要金额和日期请以原录音为准。

## 反馈

哪里不顺手，或者想要什么功能，[填一张反馈表](https://inkharbor7665.github.io/Hearlate/#feedback)就行，不用注册 GitHub，用微信、QQ 或手机号登录腾讯文档后填写。都没有的话，[在 GitHub 提问题](https://github.com/inkharbor7665/Hearlate/issues/new/choose)。请不要附上真实会议的录音、文字记录或密钥。

## 更多资料

[安装与使用指南](docs/guide.md) · [命令行与 MCP](docs/command-line.md) · [更新日志](CHANGELOG.md) · [参与贡献](CONTRIBUTING.md) · [安全说明](SECURITY.md) · [MIT](LICENSE)
