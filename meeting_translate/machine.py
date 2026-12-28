"""免费路线的翻译：Apple 系统翻译（默认）、谷歌翻译的网页接口、装在这台 Mac 上的 Hy-MT3。

三种都只会逐句翻译，写不了纪要。新增一种：providers.json 的 translators 里加一项，这里的 ENGINES
里加一个函数，实时字幕那一份接在 LiveSources.translator。
谷歌那个接口没有公开文档，随时可能限流或停用；只有用户主动选了才会用。
"""

import atexit
import json
import os
import secrets
import socket
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
from pathlib import Path

from . import apple, cloud, config, i18n, privacy, providers
from .i18n import t

GOOGLE_CODES = {"zh": "zh-CN", "zh-Hans": "zh-CN", "zh-Hant": "zh-TW"}
GOOGLE_CHARS = 4000  # 一次发太长会被拒
PRESET = providers.TRANSLATORS["hymt"]
LOAD_SECONDS = 90  # 慢的 Mac 第一次载入模型要等一会儿
_direct = urllib.request.build_opener(urllib.request.ProxyHandler({}))  # 本机地址不走系统代理


def translate(cfg, texts):
    """按顺序翻几句，返回等长的结果：{"text": 译文}，没翻成的是 {"error": 原因, "source": 原文语言}。

    谷歌和 Hy-MT3 有一句翻不成就整批抛错误。
    """
    return ENGINES[providers.free_translator(cfg) or "apple"](cfg, texts)


def _apple(cfg, texts):
    return apple.translate(texts, cfg.get("language") or "auto", cfg.get("target_language", "zh-Hans"))


def _lines(texts):
    return [" ".join(text.split()) for text in texts]


# ---------------------------------------------------------------- 谷歌


def _google(cfg, texts):
    texts = _lines(texts)
    mask = privacy.Mask() if cfg.get("hide_numbers") else None
    sent = [mask.hide(text) for text in texts] if mask else texts
    result = []
    for group in _groups(sent):
        result += _google_group(cfg, group)
    return [{"text": mask.show(text) if mask else text} for text in result]


def _groups(texts):
    """几句拼成一次请求，少发几次，不容易被限流。"""
    group, size = [], 0
    for text in texts:
        if group and size + len(text) > GOOGLE_CHARS:
            yield group
            group, size = [], 0
        group.append(text)
        size += len(text) + 1
    if group:
        yield group


def _google_group(cfg, texts):
    lines = _google_request(cfg, "\n".join(texts)).split("\n")
    if len(lines) == len(texts) and all(line.strip() for line in lines):
        return [line.strip() for line in lines]
    return [_google_request(cfg, text).strip() for text in texts]  # 行数对不上就一句一句来


def _google_request(cfg, text):
    source, target = cfg.get("language") or "auto", cfg.get("target_language", "zh-Hans")
    query = {
        "client": "gtx",
        "sl": GOOGLE_CODES.get(source, source),
        "tl": GOOGLE_CODES.get(target, target),
        "dt": "t",
    }
    url = providers.TRANSLATORS["google"]["base_url"] + "?" + urllib.parse.urlencode(query)
    data = urllib.parse.urlencode({"q": text}).encode()  # 会议内容放在正文里，不写进网址
    headers = {"Content-Type": "application/x-www-form-urlencoded;charset=utf-8"}

    def attempt():
        reply = cloud.fetch(url, headers, data, timeout=20)
        value = "".join(part[0] for part in reply[0] if part and isinstance(part[0], str))
        if not value.strip():
            raise ValueError("empty translation")
        return value

    return cloud._with_retries(attempt, 3)


# ---------------------------------------------------------------- 本机 Hy-MT3


def folder() -> Path:
    return config.app_dir() / "local-translation"


def installed() -> bool:
    return all((folder() / PRESET[name]).is_file() for name in ("server", "weights"))


def prompt(target, text):
    prompts, chinese = PRESET["prompts"], target.startswith("zh")
    name = prompts["zh_" + target] if chinese else providers.TARGETS[target][1]
    return prompts["zh" if chinese else "en"].replace("{target}", name) + text


def _hymt(cfg, texts):
    return [{"text": _hymt_one(cfg, text)} for text in _lines(texts)]


def _hymt_one(cfg, text):
    url, key = _server.address()
    body = {
        "messages": [{"role": "user", "content": prompt(cfg.get("target_language", "zh-Hans"), text)}],
        "temperature": 0,
        "max_tokens": 1024,
    }
    headers = {"Content-Type": "application/json", "Authorization": "Bearer " + key}
    request = urllib.request.Request(url + "/chat/completions", json.dumps(body).encode(), headers)
    with _direct.open(request, timeout=60) as reply:
        choice = json.load(reply)["choices"][0]
    value = choice["message"]["content"]
    if choice.get("finish_reason") == "length" or not isinstance(value, str) or not value.strip():
        raise ValueError(t("服务返回空白或截断内容"))
    return value.strip()


class Server:
    """要用时才启动，整理完随这个进程一起退出。"""

    def __init__(self):
        self.lock, self.process, self.port, self.key = threading.Lock(), None, 0, ""

    def address(self):
        with self.lock:
            if self.process is None or self.process.poll() is not None:
                self._start()
            return f"http://127.0.0.1:{self.port}/v1", self.key

    def _start(self):
        name = i18n.provider_name(PRESET["name"])
        if not installed():
            raise cloud.PermanentError(t("请先在设置里安装 {0}", name), user_facing=True)
        self.stop()
        self.key = secrets.token_hex(16)
        script = Path(__file__).resolve().parents[1] / "local_translator.py"
        self.process = subprocess.Popen(
            [sys.executable, "-IBu", str(script)],
            env={**os.environ, "LLAMA_API_KEY": self.key},
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
        )
        line = self.process.stdout.readline()  # 载入完才有这一行，没起来就是空的
        if not line:
            self.stop()
            raise cloud.PermanentError(t("{0} 没能启动，可能是内存不够", name), user_facing=True)
        self.port = json.loads(line)["port"]

    def stop(self):
        process, self.process = self.process, None
        if process is None:
            return
        process.stdin.close()
        try:
            process.wait(10)
        except subprocess.TimeoutExpired:
            process.kill()
        process.stdout.close()


_server = Server()
atexit.register(_server.stop)


def serve():
    """local_translator.py 的主体：启动 llama-server，就绪后报出端口，标准输入关了就结束它。

    隔着这一层，是因为主程序意外退出时标准输入也会关，模型不会一直占着内存。
    """
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        port = probe.getsockname()[1]
    command = [str(folder() / PRESET["server"]), "-m", str(folder() / PRESET["weights"])]
    command += ["--host", "127.0.0.1", "--port", str(port), "-c", "8192", "-np", "2", "-ngl", "99"]
    command += ["--offline", "--no-ui", "--no-slots", "--log-disable"]  # 不联网，不记录会议内容
    child = subprocess.Popen(
        command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL
    )

    def watch():
        while os.read(0, 4096):  # 不经过缓冲层，否则退出时会和这个线程抢锁而崩溃
            pass
        child.terminate()

    threading.Thread(target=watch, daemon=True).start()
    give_up = time.monotonic() + LOAD_SECONDS
    try:
        while child.poll() is None and time.monotonic() < give_up:
            try:
                with _direct.open(f"http://127.0.0.1:{port}/health", timeout=2):
                    print(json.dumps({"port": port}), flush=True)
                    return child.wait()
            except OSError:
                time.sleep(0.1)
        return 1
    finally:
        if child.poll() is None:
            child.terminate()
            try:
                child.wait(5)
            except subprocess.TimeoutExpired:
                child.kill()


ENGINES = {"apple": _apple, "google": _google, "hymt": _hymt}
