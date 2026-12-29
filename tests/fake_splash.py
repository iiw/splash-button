#!/usr/bin/env python3
"""Stands in for `splash`: same command line, health, status, models and a streamed answer. Loads no model."""
import json
import os
import signal
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from socketserver import TCPServer

args = sys.argv
model = args[args.index("--model") + 1]
port = int(args[args.index("--port") + 1])
folder = os.path.dirname(os.path.abspath(__file__))
started = time.time()
lanes = 0
lock = threading.Lock()


def event(what):
    with open(os.path.join(folder, "events"), "a") as f:
        f.write(f"{what} {model} {port} {time.time():.2f}\n")


def interrupted(*_):
    event("down")
    time.sleep(0.3)
    os._exit(0)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def answer(self, status, value):
        body = json.dumps(value).encode()
        self.send_response(status)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        if time.time() - started < 1:
            return self.answer(503, {})
        if self.path == "/status":
            return self.answer(200, {"state": {"active_lanes": lanes}})
        if self.path == "/v1/models":
            return self.answer(200, {"object": "list", "data": [{"id": model, "live": True}]})
        self.answer(200, {"path": self.path})

    def do_POST(self):
        global lanes
        body = self.rfile.read(int(self.headers["Content-Length"]))
        request = json.loads(body)
        if request["model"] != model:
            return self.answer(404, {"error": {"code": "model_not_found"}})
        with lock:
            lanes += 1
        event("request")
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        try:
            for i in range(request.get("n", 3)):
                self.wfile.write(f'data: {{"model": "{model}", "bytes": {len(body)}}}\n\n'.encode())
                self.wfile.flush()
                time.sleep(request.get("delay", 0.02))
            self.wfile.write(b"data: [DONE]\n\n")
            event("done")
        except OSError:
            event("aborted")
        finally:
            with lock:
                lanes -= 1


class Server(ThreadingHTTPServer):
    def server_bind(self):
        """Without the lookup of our own host name, which can hang for half a minute on GitHub's Macs."""
        TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]


if os.path.exists(os.path.join(folder, "fail")):
    print("error: told to fail")
    sys.exit(1)
event("up")
event("args " + " ".join(args[1:]))
signal.signal(signal.SIGINT, interrupted)
server = Server(("127.0.0.1", port), Handler)
event("listening")
server.serve_forever()
