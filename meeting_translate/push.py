"""把纪要发到群里：飞书、钉钉、企业微信、Slack 的群机器人，或者自己的服务。只在用户点了发送时才发。

机器人地址里带着令牌，谁拿到都能往群里发消息，所以和密钥一样放在钥匙串，不写进配置、日志和报错。
"""

import base64
import hashlib
import hmac
import json
import re
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from urllib.parse import quote_plus, urlsplit

from . import cloud, records, todos
from .config import UserError, describe
from .config import report as log
from .providers import LOCAL_HOSTS
from .quality import STAMP, fmt_time

MOST = 10  # 一次最多发几条，超过的不发，免得刷屏和被限流
FOOT = "由 AI 根据录音整理，可能有认错的地方。"


@dataclass(frozen=True)
class Target:
    name: str
    hosts: tuple  # 地址必须是这几家的，防止填错地方。空的表示不限
    size: int  # 一条最多多少字节


TARGETS = {
    "feishu": Target("飞书", ("open.feishu.cn", "open.larksuite.com"), 15000),
    "dingtalk": Target("钉钉", ("oapi.dingtalk.com",), 15000),
    "wecom": Target("企业微信", ("qyapi.weixin.qq.com",), 4096),
    "slack": Target("Slack", ("hooks.slack.com",), 12000),
    "webhook": Target("自定义地址", (), 0),
}
REASONS = {
    ("feishu", 19021): "签名不对，请检查签名密钥和电脑时间",
    ("feishu", 19022): "机器人设了 IP 白名单，这台电脑不在里面",
    ("feishu", 19024): "机器人设了关键词，请加上「会议纪要」",
    ("dingtalk", 310000): "没通过机器人的安全设置。请检查加签密钥，或把「会议纪要」加进关键词",
    ("wecom", 93000): "机器人地址不对，或机器人已被移除",
    ("wecom", 45009): "发得太频繁，请过一会儿再试",
}


def _secret(target, suffix=""):
    return cloud.keychain_key(
        f"hearlate-push-{target}{suffix}", f"HEARLATE_PUSH_{target}{suffix}".upper().replace("-", "_")
    )


def ready():
    """哪几处填好了地址。"""
    return [{"id": k, "name": t.name, "ready": bool(_secret(k))} for k, t in TARGETS.items()]


def _address(target):
    url = _secret(target).strip()
    name = TARGETS[target].name
    if not url:
        raise UserError(f"还没填{name}的机器人地址" if target != "webhook" else "还没填自定义地址")
    parts = urlsplit(url)
    host = parts.hostname or ""
    if host in LOCAL_HOSTS:
        return url
    if parts.scheme != "https" or not host or parts.username is not None:
        raise UserError("地址要以 https:// 开头")
    if TARGETS[target].hosts and host not in TARGETS[target].hosts:
        raise UserError(f"这不是{name}的机器人地址")
    return url


def _text(meeting, target):
    """群里点不了录音时间，去掉。「<」会被当成 @ 人或链接，换掉，免得会议内容里的字触发 @所有人。"""
    safe = (
        (lambda s: s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;"))
        if target == "slack"
        else (lambda s: s.replace("<", "＜"))
    )
    lines = [f"{meeting['date_text']}，时长 {fmt_time(meeting['duration'])}"]
    for raw in meeting["summary"].splitlines():
        line = STAMP.sub("", raw).replace("〔时间待核实〕", "").rstrip()
        line = safe(re.sub(r"\s{2,}", " ", line))
        if line.startswith("#"):
            star = "*" if target == "slack" else "**"
            lines += ["", f"{star}{line.lstrip('# ')}{star}"]
        elif m := todos.BOX.match(line):
            lines.append(f"- {'☐' if m[1] == ' ' else '☑'} {m[2]}")
        elif line:
            lines.append(line)
    return "\n".join([*lines, "", FOOT])


def split(text, size):
    """按行分成几条，每条不超过 size 字节。一行就超过的从中间断开，不切坏一个字。"""
    out, current = [], ""
    for line in text.split("\n"):
        while len(line.encode()) > size:
            head = line.encode()[:size].decode(errors="ignore")
            out += [current] if current.strip() else []
            out, current, line = [*out, head], "", line[len(head) :]
        joined = f"{current}\n{line}" if current else line
        if len(joined.encode()) > size:
            out, joined = [*out, current], line
        current = joined
    return [x.strip("\n") for x in [*out, current] if x.strip()]


def _sign(key, message):
    return base64.b64encode(hmac.new(key.encode(), message.encode(), hashlib.sha256).digest()).decode()


def _body(target, url, secret, title, text):
    """返回要发到的地址和内容。飞书把「时间\\n密钥」当钥匙签空内容，钉钉拿密钥签「时间\\n密钥」，两家不一样。"""
    match target:
        case "feishu":
            card = {
                "schema": "2.0",
                "header": {"title": {"tag": "plain_text", "content": title}, "template": "blue"},
                "body": {"elements": [{"tag": "markdown", "content": text}]},
            }
            body = {"msg_type": "interactive", "card": card}
            if secret:
                now = str(int(time.time()))
                body.update(timestamp=now, sign=_sign(f"{now}\n{secret}", ""))
        case "dingtalk":
            body = {
                "msgtype": "markdown",
                "markdown": {"title": title, "text": f"### {title}\n\n{text}"},
            }
            if secret:
                now = str(int(time.time() * 1000))
                sign = quote_plus(_sign(secret, f"{now}\n{secret}"))
                url += f"&timestamp={now}&sign={sign}"
        case "wecom":
            body = {"msgtype": "markdown", "markdown": {"content": text}}
        case "slack":
            body = {"text": text}
    return url, body


def _post(target, url, body):
    name = TARGETS[target].name
    request = urllib.request.Request(
        url,
        json.dumps(body, ensure_ascii=False).encode(),
        {"Content-Type": "application/json; charset=utf-8"},
    )
    try:
        with cloud._opener.open(request, timeout=20) as r:
            raw = r.read(20000)
    except urllib.error.HTTPError as exc:
        log(f"push {target}: HTTP {exc.code}")
        why = "，请检查地址" if exc.code in (400, 401, 403, 404, 410) else ""
        raise UserError(f"{name}没有收下（HTTP {exc.code}）{why}") from None  # 原来的报错里有地址
    except (OSError, ValueError) as exc:
        log(f"push {target}: {describe(exc)}")
        raise UserError(f"连不上{name}，不确定有没有发出去，请先到群里看看") from None
    try:
        reply = json.loads(raw)
    except ValueError:
        return  # Slack 只回 ok
    if target in ("webhook", "slack") or not isinstance(reply, dict):
        return
    code = reply.get("code", reply.get("errcode", 0))
    if code:
        log(f"push {target}: code {code}")
        raise UserError(f"{name}没有收下：{REASONS.get((target, code), f'错误码 {code}')}")


def send(folder, target):
    """发一场会议的纪要，返回发了几条。"""
    if target not in TARGETS:
        raise UserError("不支持发到这里")
    folder = records.locate(folder)
    raw = records.load(folder)
    meeting = records.shown(raw)
    if not meeting["summary"].strip():
        raise UserError("这场会议还没有纪要")
    url, name = _address(target), meeting["name"] or folder.name
    if target == "webhook":
        keys = ("started", "duration", "language", "target_language", "summary")
        _post(target, url, {"name": name, **{k: meeting[k] for k in keys}, "todos": todos.of(raw)})
        return 1
    secret, title = _secret(target, "-secret").strip(), f"{name} 会议纪要"
    text = _text(meeting, target)
    if target in ("wecom", "slack"):  # 这两家没有单独的标题
        star = "*" if target == "slack" else "**"
        text = f"{star}{title.replace('<', '＜')}{star}\n{text}"
    parts = split(text, TARGETS[target].size)
    if len(parts) > MOST:
        parts = [*parts[: MOST - 1], "太长，后面的没有发，请在 Hearlate 里看。"]
    for number, part in enumerate(parts, 1):
        head = f"{title}（{number}/{len(parts)}）" if len(parts) > 1 else title
        try:
            _post(target, *_body(target, url, secret, head, part))
        except UserError as exc:
            if number == 1:
                raise
            raise UserError(f"只发出去前 {number - 1} 条，共 {len(parts)} 条。{exc}") from None
    return len(parts)
