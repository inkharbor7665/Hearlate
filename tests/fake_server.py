"""本机假服务器：记下收到的请求，按路径返回事先写好的回答。测试不连真实的云服务。"""

import json
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer


class FakeServer:
    def __init__(self):
        self.requests, self.replies = [], {}
        outer = self

        class Handler(BaseHTTPRequestHandler):
            def handle_any(self):
                body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
                path, _, query = self.path.partition("?")
                sent = {
                    "method": self.command,
                    "path": path,
                    "query": query,
                    "headers": dict(self.headers),
                    "body": body,
                }
                outer.requests.append(sent)
                reply = outer.replies.get(path, (404, {}))
                if isinstance(reply, list):
                    reply = reply.pop(0) if len(reply) > 1 else reply[0]
                if callable(reply):
                    reply = reply(sent)
                status, data = reply if isinstance(reply, tuple) else (200, reply)
                raw = json.dumps(data).encode()
                self.send_response(status)
                if status in (301, 302, 307):
                    self.send_header("Location", data["to"])
                self.send_header("Content-Length", str(len(raw)))
                self.end_headers()
                self.wfile.write(raw)

            do_GET = do_POST = do_DELETE = handle_any

            def log_message(self, *args):
                pass

        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.url = f"http://127.0.0.1:{self.server.server_port}"
        threading.Thread(target=self.server.serve_forever, args=(0.01,), daemon=True).start()

    def close(self):
        self.server.shutdown()
        self.server.server_close()

    def json(self, index=-1):
        return json.loads(self.requests[index]["body"])


def chat_reply(text, **extra):
    return {"choices": [{"message": {"content": text}, "finish_reason": "stop", **extra}]}
