"""纪要里的待办。写成 Markdown 的「- [ ] 」，勾掉就改成「- [x] 」，纪要本身就是唯一的记录。

旧纪要没有方框，按小节标题认；勾的时候补上方框。
"""

import hashlib
import re

from . import archive, config, records
from .config import UserError
from .i18n import t
from .quality import STAMP

BOX = re.compile(r"^\s*[-*•]\s+\[([ xX])\]\s+(.+)$")
ITEM = re.compile(r"^\s*[-*•]\s+(.+)$")
HEADING = re.compile(
    r"要做的事|待办|行动项|下一步|约定的事|接下来的计划|布置的作业"
    r"|\b(?:action items?|next steps?|to-?dos?|tasks)\b"
    r"|\b(?:pr[oó]ximos pasos|siguientes pasos|tareas|elementos de acci[oó]n|puntos de acci[oó]n|acciones a seguir|plan de acci[oó]n)\b"
    r"|\b(?:pr[oó]ximos passos|tarefas|pend[eê]ncias|itens de a[cç][aã]o|pontos de a[cç][aã]o|a[cç][oõ]es a tomar|plano de a[cç][aã]o)\b",
    re.I,
)


def _lines(summary):
    """逐行认，返回（第几行，做完没有，内容）。"""
    lines = summary.splitlines()
    boxes = [(i, m[1] != " ", m[2].strip()) for i, x in enumerate(lines) if (m := BOX.match(x))]
    if boxes:
        return boxes
    found, inside = [], False
    for i, line in enumerate(lines):
        if line.lstrip().startswith("#"):
            inside = bool(HEADING.search(line))
        elif inside and (m := ITEM.match(line)):
            found.append((i, False, m[1].strip()))
    return found


def _keyed(summary):
    """编号由内容算出来，重写纪要后旧编号自然失效，不会勾错。"""
    seen = {}
    for line, done, text in _lines(summary):
        key = hashlib.sha256(text.encode()).hexdigest()[:10]
        seen[key] = seen.get(key, 0) + 1
        yield line, (f"{key}-{seen[key]}" if seen[key] > 1 else key), done, text


def of(meeting):
    """一场会议的待办。time 是第一处依据在录音里的秒数，没有时为 None。"""
    names = {k: v for k, v in meeting.get("speakers", {}).items() if v}
    items = []
    for _, key, done, text in _keyed(meeting["summary"]):
        stamp = STAMP.search(text)
        shown = STAMP.sub("", text).replace("〔时间待核实〕", "")
        shown = re.sub(r"\s+", " ", records.rename(shown, names)).strip()
        when = records.seconds(stamp[1]) if stamp else None
        items.append({"id": key, "text": shown, "done": done, "time": when})
    return items


def every(days=0, include_done=False):
    """全部会议的待办，新的会议在前。days 为 0 表示不限时间。"""
    since = records.days_ago(days)
    out = []
    for folder, meeting in records.every():
        if days and records.when(meeting["started"]) < since:
            continue
        head = {"folder": str(folder), "name": meeting["name"] or folder.name}
        head["started"] = meeting["started"]
        out += [{**head, **item} for item in of(meeting) if include_done or not item["done"]]
    return out


def mark(folder, keys, done=True):
    """勾掉或取消。有一条对不上就都不改。"""
    folder = records.locate(folder)
    with records.editing(folder):
        meeting = records.load(folder)
        lines = meeting["summary"].splitlines()
        items = list(_keyed(meeting["summary"]))
        if not keys or not set(keys) <= {key for _, key, _, _ in items}:
            raise UserError(t("纪要改过了，请刷新待办后再试"))
        # 旧纪要要一次补上全部方框。只补勾的那条，其余的下次就认不出来了
        for line, key, was, text in items:
            indent = lines[line][: len(lines[line]) - len(lines[line].lstrip())]
            lines[line] = f"{indent}- [{'x' if (done if key in keys else was) else ' '}] {text}"
        meeting["summary"] = "\n".join(lines)
        archive.rewrite(folder, meeting, config.load_config()["exports"])
    return of(meeting)
