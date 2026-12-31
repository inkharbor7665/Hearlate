# 参与贡献 / Contributing

[中文](#中文) · [English](#english)

## 中文

欢迎提问题、改文档、修缺陷、加功能。小改动可以直接提 PR。较大的改动请先开 issue 说一下想法，免得白做。

### 先看这几条

- **不要提交真实数据。** 会议录音、转写、客户词库、日志、密钥、证书和个人路径都不行。测试和截图一律用虚构内容。
- 测试不连真实云服务，不用个人钥匙串，不改动已安装的应用。
- macOS 客户端在根目录，Python 后端在 `meeting_translate/`，Windows 客户端在 `windows/`。示例和商务核对页面共用 `windows/review/`，两个客户端分别测试。

### 跑测试

macOS 只需要 Xcode 命令行工具。测试使用临时目录和临时钥匙串，不需要密钥，也不下载模型。本机没有带 NumPy 的 Python 时，首次运行会下载一份，约 30 MB。

```bash
bash tests/run.sh
```

```bash
./build.sh --dry
```

Windows 需要 Node.js 22 和 Google Chrome。

```powershell
Set-Location windows
npm ci
npm test
```

在 macOS 上跑 Windows 客户端的测试时，把最后的桌面测试单独加上 `--use-mock-keychain`，免得碰到个人钥匙串：

```bash
node tests/credentials.cjs && node tests/i18n.cjs && node tests/mic.cjs && node tests/engine.cjs && node tests/phase1.cjs && node tests/phase2.cjs && node tests/interface.cjs && node tests/review.cjs && npx electron --use-mock-keychain tests/desktop.cjs
```

可在 `tests/quote_pairs.json` 补充虚构例句，每组给出原文、正确译文和容易漏报的错误译文。Python 与 JavaScript 都会检查这份样例。

Python 代码用 Ruff 检查：`ruff check .` 和 `ruff format --check .`。

### 改代码时容易踩的坑

- 录音的两条时间轴要对齐。只有送去识别的副本可以降噪，原始录音不动。
- 云端明确返回空文本时保留空白。失败重试只补失败的那几段。
- 改路径或配置项时，Swift、Python 和安装脚本要一起核对。默认值只有一份，在 `meeting_translate/defaults.json`。
- 版本号有两处：`build.sh` 和 `windows/package.json`（连同 `package-lock.json`）。两边要一致，自动测试会检查。

### 提 PR

- 一个 PR 只做一件事，写清楚改了什么、为什么。
- 写明怎么验证的。没测的部分直接写「未测」。
- 用户能感觉到的变化，在 `CHANGELOG.md` 的「未发布」下加一行。

提交的代码按本项目的 [MIT 许可证](LICENSE) 发布。安全问题请看 [SECURITY.md](SECURITY.md)，不要发公开 issue。

## English

Issues, documentation fixes, bug fixes and features are all welcome. Send small changes as a pull request directly. For anything larger, please open an issue first. English and Chinese are both fine.

- **Never commit real data**: no recordings, transcripts, glossaries, logs, API keys, certificates or personal paths. Use made-up content in tests and screenshots.
- Tests must not call real cloud services, use a personal keychain, or touch an installed copy of the app.
- The macOS client is in the repository root, its Python backend in `meeting_translate/`, and the Windows client in `windows/`. Both clients use `windows/review/` for the sample and business review.

**macOS tests** only need the Xcode command line tools: `bash tests/run.sh`, then `./build.sh --dry`. If you have no Python with NumPy, the first run downloads one (about 30 MB).

For a new number or currency check, add a fictional source sentence, a correct translation and an incorrect one to `tests/quote_pairs.json`. Both clients test against this file.

**Windows tests** need Node.js 22 and Google Chrome: run `npm ci` and `npm test` in `windows/`. On a Mac, run the test files one by one and start the desktop test with `npx electron --use-mock-keychain tests/desktop.cjs`, so it stays away from your keychain.

**Python style** is checked with `ruff check .` and `ruff format --check .`.

Things that are easy to break:

- The two audio tracks must stay aligned in time. Only the copy sent to speech recognition may be denoised.
- When the cloud service explicitly returns empty text, keep it empty. Retries fill in failed segments only.
- After changing a path or a setting, check Swift, Python and the install script together. Defaults live only in `meeting_translate/defaults.json`.
- The version number is in `build.sh` and in `windows/package.json` with its lock file. They must match, and CI checks this.

Keep each pull request to one topic, say how you tested it, and say plainly what you did not test. Add user-visible changes under 未发布 (Unreleased) in `CHANGELOG.md`. Contributions are released under the [MIT License](LICENSE). Report security problems as described in [SECURITY.md](SECURITY.md), not in a public issue.
