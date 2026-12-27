# 安全说明 / Security

## 报告漏洞

请用 GitHub 的私密渠道报告：打开仓库的 [Security 页面](https://github.com/inkharbor7665/Hearlate/security)，点「Report a vulnerability」。不要发公开 issue，也不要附上真实会议的录音、转写或密钥，用虚构内容复现即可。

请写明平台和版本、复现步骤，以及可能造成的影响。这是个人维护的项目，不承诺固定的回复时间。修好后会在 [更新日志](CHANGELOG.md) 里说明，你愿意的话会署名致谢。

只修 `main` 分支和最新版本。

## 特别关心的问题

- 密钥被写进日志、配置、命令历史或存档。
- 录音或转写被发到说明以外的地方，或在会后整理时丢失。
- 会议内容、会议名或服务返回的文本被当成代码、网页脚本或路径执行。
- 安装脚本覆盖或删除了不属于本应用的文件。

## 已知的边界，不算漏洞

- 本地的录音、转写和存档没有由本应用加密。
- 使用在线服务时，音频或文本会发给你配置的服务商。详见 [README.zh-CN.md](README.zh-CN.md#数据流和隐私) 的「数据流和隐私」。
- 系统音频包含所有应用播放的声音，不只是会议。

---

## Reporting a vulnerability

Please report privately: open the repository's [Security page](https://github.com/inkharbor7665/Hearlate/security) and choose "Report a vulnerability". Do not open a public issue, and do not attach real recordings, transcripts or API keys.

Include the platform and version, steps to reproduce, and the impact. This project is maintained by one person, so there is no guaranteed response time. Fixes are noted in the [changelog](CHANGELOG.md), with credit if you want it. Only `main` and the latest version receive fixes.

Local recordings and transcripts are not encrypted by Hearlate, and online services receive the data described in [README.md](README.md#data-flow-and-privacy). These are known limits rather than vulnerabilities.
