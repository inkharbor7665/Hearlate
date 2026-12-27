"""会议纪要模板。用户可以在数据目录放一份同格式的 templates.json 增加模板，或用相同编号覆盖自带的。"""

import json
from pathlib import Path

from .config import app_dir, report
from .i18n import t


def load():
    items = json.loads(Path(__file__).with_name("templates.json").read_text(encoding="utf-8"))
    known = {item["id"]: item for item in items}
    own = app_dir() / "templates.json"
    if own.is_file():
        try:
            for item in json.loads(own.read_text(encoding="utf-8")):
                if not all(isinstance(item[k], str) and item[k].strip() for k in ("id", "name")):
                    raise ValueError(t("缺少编号或名称"))
                if not item["sections"] or not all(isinstance(s, str) for s in item["sections"]):
                    raise ValueError(t("缺少小节"))
                known[item["id"]] = {"description": t("自定义模板"), **item}
        except (OSError, ValueError, KeyError, TypeError) as exc:
            report(f"custom templates ignored: {type(exc).__name__}")
    return known


def pick(name):
    known = load()
    return known.get(name) or known["general"]
