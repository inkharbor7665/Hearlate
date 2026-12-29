"""会议记录的命令行入口，界面也用它。每行输出一个 JSON：先是若干 progress，最后一行是 result 或 error。

例子：python hearlate.py list
     python hearlate.py import 录音.mp3 --name 周会 --language en
     python hearlate.py search "报价 交期"
"""

import argparse
import contextlib
import json
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from meeting_translate.config import describe, init_first_run, log, use_local_packages  # noqa: E402
from meeting_translate.i18n import t  # noqa: E402

use_local_packages()  # 要在导入 NumPy 之前


def parse(argv):
    parser = argparse.ArgumentParser(description=t("查看、导出和重新整理 Hearlate 的会议记录"))
    commands = parser.add_subparsers(dest="command", required=True)

    def add(name, text, *folder):
        sub = commands.add_parser(name, help=text)
        for item in folder:
            sub.add_argument(item)
        return sub

    add("list", t("列出全部会议"))
    add("templates", t("列出纪要模板"))
    add("show", t("显示一场会议"), "folder")
    sub = add("search", t("在全部会议里找"), "query")
    sub.add_argument("--limit", type=int, default=100)
    sub = add("export", t("导出"), "folder")
    sub.add_argument("--format", required=True, choices=["srt", "vtt", "md", "json", "csv", "txt"])
    sub.add_argument("--text", default="both", choices=["both", "source", "target"])
    sub.add_argument("--out", default="")
    sub = add("import", t("整理已有的录音或视频，可以一次给多个文件或文件夹"))
    sub.add_argument("file", nargs="+")
    sub.add_argument("--name", default="")
    sub.add_argument("--language", default="")
    add("ask", t("针对一场会议提问"), "folder", "question")
    sub = add("ask-all", t("在全部会议里找答案"), "question")
    sub.add_argument("--days", type=int, default=0, help=t("只看最近几天"))
    sub = add("digest", t("把最近几场会议合成一份汇总"))
    sub.add_argument("--days", type=int, default=7)
    sub = add("assist", t("开会时的帮手"), "directory")
    sub.add_argument("--mode", default="recap", choices=["recap", "reply", "say"])
    sub.add_argument("--text", default="")
    sub.add_argument("--minutes", type=int, default=5)
    sub = add("live-minutes", t("生成或更新实时滚动会议纪要"), "directory")
    sub.add_argument("--force", action="store_true")
    sub = add("draft", t("起草会后要发的邮件或情况说明，不会发送"), "folder")
    sub.add_argument("--kind", default="email", choices=["email", "update"])
    sub.add_argument("--language", default="", help=t("默认：邮件用对方的语言，情况说明用译文语言"))
    sub.add_argument("--instructions", default="")
    add("chapters", t("按话题分段，列出目录"), "folder")
    add("suggest-terms", t("挑出值得加进词库的专有名词，只给建议"), "folder")
    sub = add("prepare", t("开会前看：以前跟这个人或这件事有关的会谈到哪了"), "about")
    sub.add_argument("--days", type=int, default=0)
    add("guess-names", t("猜发言人叫什么，只给建议"), "folder")
    sub = add("correct", t("改掉认错的词"), "folder", "wrong", "right")
    sub.add_argument("--remember", action="store_true", help=t("以后的会议也这么改"))
    sub = add("redo", t("用存档的录音重新识别"), "folder")
    sub.add_argument("--language", default="")
    sub = add("todos", t("列出全部会议里没做完的待办"))
    sub.add_argument("--days", type=int, default=0, help=t("只看最近几天的会议"))
    sub.add_argument("--all", action="store_true", help=t("做完的也列出来"))
    sub = add("todo-done", t("勾掉待办"), "folder")
    sub.add_argument("id", nargs="+")
    sub.add_argument("--undo", action="store_true", help=t("改回没做完"))
    add("storage", t("看各场会议的录音占多少空间"))
    sub = add("drop-audio", t("把录音移到废纸篓，文字和纪要留着"))
    sub.add_argument("folder", nargs="*")
    sub.add_argument(
        "--older-than", type=int, default=0, metavar=t("天数"), help=t("清理这么多天以前的全部会议")
    )
    add("push-targets", t("列出能发到哪里，以及地址填好没有"))
    sub = add("push", t("把纪要发到群里"), "folder")
    sub.add_argument("--to", required=True, choices=["feishu", "dingtalk", "wecom", "slack", "webhook"])
    sub = add("speech-pack", t("Mac 自带识别的语音包：列出，或下载一种"))
    sub.add_argument("--install", default="", help=t("语言代码"))
    add("mcp", t("给 AI 工具用的 MCP 服务，从标准输入读"))
    add("check-lines", t("实时字幕核对金额和付款条件，从标准输入读"))
    sub = add("minutes-text", t("取出写纪要要给 AI 的文字，复制给你自己的 AI"), "folder")
    sub.add_argument("--template", default="")
    sub = add("summarize", t("重写纪要"), "folder")
    sub.add_argument("--template", default="")
    sub.add_argument("--instructions", default="")
    sub = add("translate", t("换一种译文语言，或补上没翻成的"), "folder")
    sub.add_argument("--target", required=True)
    sub = add("rename", t("改会议名或发言人名字"), "folder")
    sub.add_argument("--speakers", type=json.loads)
    sub.add_argument("--name")
    for name, text in (("models", t("列出能用的模型")), ("check", t("测试服务能不能用"))):
        sub = add(name, text)
        sub.add_argument("--kind", required=True, choices=["chat", "speech", "translator"])
        sub.add_argument("--provider", required=True)
        sub.add_argument("--base-url", default="")
        if name == "check":
            sub.add_argument("--model", default="")
            sub.add_argument("--key-stdin", action="store_true", help=argparse.SUPPRESS)
    sub = add("check-standard", "Check all-in-one speech, translation and minutes with a key from stdin")
    sub.add_argument("--provider", default="xai")
    return parser.parse_args(argv)


def run(args, listen):
    from meeting_translate import assistant, library, push, records, system, templates, todos

    match args.command:
        case "list":
            return {"meetings": [records.brief(folder, m) for folder, m in records.every()]}
        case "templates":
            return {
                "templates": [
                    {"id": item["id"], "name": t(item["name"]), "description": t(item["description"])}
                    for item in templates.load().values()
                ]
            }
        case "show":
            return {"meeting": library.show(args.folder)}
        case "search":
            return {"hits": records.search(args.query, max(1, args.limit))}
        case "export":
            return {"path": str(library.export(args.folder, args.format, args.text, args.out))}
        case "import":
            if len(args.file) > 1 or Path(args.file[0]).expanduser().is_dir():
                return {"results": library.import_many(args.file, args.language, listen)}
            folder, note = library.import_file(args.file[0], args.name, args.language, listen)
            return {"folder": folder, "note": note}
        case "ask":
            return {"answer": library.ask(args.folder, args.question)}
        case "ask-all":
            return assistant.ask_all(args.question, max(0, args.days))
        case "digest":
            return assistant.digest(max(1, args.days))
        case "assist":
            return {
                "answer": assistant.assist(args.directory, args.mode, args.text, max(1, args.minutes))
            }
        case "live-minutes":
            return assistant.live_minutes(args.directory, force=args.force)
        case "draft":
            return assistant.draft(args.folder, args.kind, args.language, args.instructions)
        case "chapters":
            return {"chapters": assistant.chapters(args.folder)}
        case "suggest-terms":
            return {"terms": assistant.suggest_terms(args.folder)}
        case "prepare":
            return assistant.prepare(args.about, args.days)
        case "guess-names":
            return {"names": assistant.guess_names(args.folder)}
        case "correct":
            return {"changed": library.correct(args.folder, args.wrong, args.right, args.remember)}
        case "redo":
            return {"folder": str(library.redo(args.folder, args.language, listen))}
        case "todos":
            return {"todos": todos.every(max(0, args.days), args.all)}
        case "todo-done":
            return {"todos": todos.mark(args.folder, args.id, not args.undo)}
        case "storage":
            return library.storage()
        case "drop-audio":
            return library.drop_audio(args.folder, args.older_than)
        case "push-targets":
            return {"targets": push.ready()}
        case "push":
            return {"sent": push.send(args.folder, args.to)}
        case "speech-pack":
            if args.install:
                system.install(args.install, listen)
            return {"languages": system.languages()}
        case "minutes-text":
            return {"text": library.clipboard_text(args.folder, args.template)}
        case "summarize":
            return {"summary": library.summarize(args.folder, args.template, args.instructions)}
        case "translate":
            return {"folder": str(library.translate(args.folder, args.target, listen))}
        case "rename":
            return {"folder": str(library.rename(args.folder, args.speakers, args.name))}
        case "models":
            return {"models": library.models(args.kind, args.provider, args.base_url)}
        case "check":
            key = sys.stdin.read(2049) if args.key_stdin else None
            return library.check(args.kind, args.provider, args.base_url, args.model, key=key)
        case "check-standard":
            return library.check_standard(sys.stdin.read(2049), args.provider)


def main(argv=None):
    out = sys.stdout

    def emit(kind, **values):
        out.write(json.dumps({"type": kind, **values}, ensure_ascii=False) + "\n")
        out.flush()

    def listen(state, message):
        if state == "running":
            percent = re.search(r"(\d{1,3})%", message)
            emit("progress", message=message, percent=int(percent[1]) if percent else None)

    args = parse(argv)
    init_first_run()
    if args.command == "mcp":
        from meeting_translate import mcp

        with contextlib.redirect_stdout(sys.stderr):
            mcp.serve(out=out)
        return 0
    if args.command == "check-lines":
        from meeting_translate import apple

        with contextlib.redirect_stdout(sys.stderr):
            apple.serve_checks(sys.stdin, out)
        return 0
    try:
        with contextlib.redirect_stdout(sys.stderr):  # 日志不能混进 JSON
            result = run(args, listen)
    except Exception as exc:
        log("app", f"{args.command} failed: {describe(exc)}")
        if getattr(exc, "user_facing", False):
            emit("error", message=str(exc))
        elif isinstance(exc, (ValueError, FileNotFoundError)):
            emit("error", message=t("操作没有完成"))
        else:
            emit("error", message=t("操作没有完成（{0}）", type(exc).__name__))
        return 1
    emit("result", **result)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
