# 命令行和接入 AI 工具

界面能做的整理工作，命令行也能做。先在终端里设好两个变量：

```bash
APP="/Applications/Hearlate.app/Contents/Resources"
hearlate() { "$APP/python/bin/python3.12" -IB "$APP/py/hearlate.py" "$@"; }
```

每行输出一个 JSON。处理中的是 `progress`，最后一行是 `result` 或 `error`。下面的「会议文件夹」要写完整路径，用 `hearlate list` 可以查到。

## 常用命令

| 命令 | 作用 |
| --- | --- |
| `hearlate list` | 列出全部会议 |
| `hearlate search "报价 交期"` | 在全部会议里找。多个词要同时出现 |
| `hearlate import 录音.mp3 --name 周会 --language en` | 整理已有的录音或视频，只读原文件。可以一次给多个文件或文件夹，导入过的会跳过 |
| `hearlate export 会议文件夹 --format srt --text target` | 导出。格式有 `srt`、`vtt`、`md`、`csv`、`json`、`txt`；内容可选双语 `both`、原文 `source`、译文 `target` |
| `hearlate summarize 会议文件夹 --template sales` | 换模板重写纪要。`hearlate templates` 列出全部模板 |
| `hearlate translate 会议文件夹 --target en` | 换一种译文语言，或补上没翻成的 |
| `hearlate rename 会议文件夹 --name 新名字 --speakers '{"对方 1":"王经理"}'` | 改会议名和发言人名字 |
| `hearlate correct 会议文件夹 错词 对词 --remember` | 改掉认错的词。`--remember` 表示以后的会议也这么改 |
| `hearlate redo 会议文件夹 --language pt` | 用存档的录音重新识别，比如换了服务或选错了语言 |
| `hearlate ask 会议文件夹 "交期定了吗"` | 针对一场会议提问 |
| `hearlate ask-all "上次报价多少" --days 30` | 在全部会议里找答案，标出是哪一场、哪一分钟 |
| `hearlate digest --days 7` | 把最近几场会议合成一份汇总 |
| `hearlate todos` | 列出各场会议没做完的待办。`--days 7` 只看最近几天，`--all` 连做完的也列 |
| `hearlate todo-done <文件夹> <编号>…` | 勾掉待办，`--undo` 改回来。重写纪要后要重新勾 |
| `hearlate draft <文件夹>` | 起草给对方的跟进邮件，用对方的语言写，附译文核对。`--kind update` 改写成给同事的情况说明。只起草，不发送 |
| `hearlate prepare "王经理"` | 开会前看：以前跟这个人或这件事有关的会谈到哪、双方还欠着什么 |
| `hearlate chapters <文件夹>` | 按话题分段，列出目录，存进这场会议 |
| `hearlate storage` | 看各场会议的录音占多少空间 |
| `hearlate drop-audio <文件夹>…` | 把录音移到废纸篓，文字、译文和纪要留着。`--older-than 90` 清理 90 天以前的全部会议 |
| `hearlate suggest-terms <文件夹>` | 挑出会上说到的专有名词，供加进词库。只建议，不自动加 |
| `hearlate guess-names <文件夹>` | 按自我介绍猜「对方 1」是谁，给出依据。只建议，不自动改名 |
| `hearlate push <文件夹> --to feishu` | 把纪要发到群里：`feishu`、`dingtalk`、`wecom`、`slack`，或发到自己的服务 `webhook` |
| `hearlate push-targets` | 列出能发到哪里，以及地址填好没有 |
| `hearlate speech-pack` | 列出 Mac 自带识别支持的语言。加 `--install pt` 下载一种 |

单语导出只保留所选语言，缺译处显示「〔翻译待补〕」。单语 JSON 仅包含段落、起止时间、发言人和所选文本。双语 JSON 含完整记录和个人笔记，分享前请检查。标题、发言人和文本本身仍可能包含私人信息。

`redo` 没有全部做完时，原来的记录不变。做完后，旧的会议数据另存在同一个文件夹里，录音不会重新压缩。

`ask-all`、`digest` 和 `prepare` 会把多场会议的内容发给翻译服务。字数超过上限时，提问只带最相关的部分，汇总先舍掉最早的几场，结果里的 `skipped` 是舍掉的场数。

### 自定义纪要模板

在数据目录放一份 `templates.json`，格式和自带的 [templates.json](../meeting_translate/templates.json) 一样。编号相同时用你的。

## 让 AI 工具查会议记录

Hearlate 带一个 MCP 服务，Claude、ChatGPT 桌面版等支持 MCP 的工具可以用它列出、搜索和阅读会议记录。它只读，自己不联网。**但 AI 工具读到的会议内容，会发给那个工具背后的模型。**

用 JSON 配置的工具，加上这一段：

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

改过数据目录时，再加上 `"env": {"MEETING_HOME": "你的数据目录"}`。

| 工具 | 作用 |
| --- | --- |
| `list_meetings` | 按时间列出会议，可以限定日期 |
| `search_meetings` | 在全部会议里找词 |
| `list_todos` | 列出未完成待办，可用 `days` 指定最近几天 |
| `read_meeting` | 读一场会议的纪要，或者带时间的逐字记录 |

读取 `part=transcript` 时，指定 `from_time` 可跳到某个时间。长记录返回 `next_paragraph` 时，把该数字作为下一次请求的 `paragraph`。段号从 1 开始，优先于时间，能区分同一秒内的多段发言。
