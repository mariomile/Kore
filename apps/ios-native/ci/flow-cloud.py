#!/usr/bin/env python3
"""A Kore Cloud for the flows that let AI apps in (AgentApprovalFlowTests on
the iPhone, AgentApprovalFlowUITests on the Mac): the routes of Worker 0.16.0
the app calls, with nothing behind them. Never a real Cloud, key or vault.

    python3 ci/flow-cloud.py <port>

Every key is let in and has a Cloud of its own, so flows never meet. It starts
with Claude and an app Kore has no logo for. A request exists for any id: one
that starts with `a` comes from ChatGPT, any other from an app that only calls
itself ChatGPT. The page's number is 47.
"""
import http.server, json, re, sys, threading, urllib.parse

NUMBERS, RIGHT = [12, 47, 83], 47
lock = threading.Lock()
clouds = {}


def cloud(key):
    return clouds.setdefault(key, {"ended": set(), "agents": [
        {"id": "claude:1", "name": "Claude", "access": "write", "host": "claude.ai", "createdAt": "2026-12-20T09:00:00Z"},
        {"id": "tides:1", "name": "Tides", "access": "read", "host": "tides.example", "createdAt": "2026-12-21T09:00:00Z"},
    ]})


class Cloud(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def answer(self, status, body=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        if data:
            self.send_header("content-type", "application/json")
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_call(self):
        raw = self.rfile.read(int(self.headers.get("content-length") or 0))
        path = urllib.parse.unquote(self.path.split("?")[0])
        call = (self.command, path)
        if call == ("GET", "/info"):
            return self.answer(200, {"version": "0.16.0"})
        key = (self.headers.get("authorization") or "").removeprefix("Bearer ")
        if not key:
            return self.answer(401, {"error": "unauthorized"})
        with lock:
            mine = cloud(key)
            if call == ("GET", "/agents"):
                return self.answer(200, {"agents": mine["agents"]})
            if self.command == "DELETE" and path.startswith("/agents/"):
                mine["agents"] = [agent for agent in mine["agents"] if agent["id"] != path.removeprefix("/agents/")]
                return self.answer(204)
            request = re.fullmatch(r"/approvals/([0-9a-f]+)", path)
            if request:
                return self.approval(mine, request[1], json.loads(raw or b"{}"))
        if call == ("GET", "/devices"):
            return self.answer(200, {"devices": [], "storage": None, "files": None})
        if call == ("GET", "/sync/changes"):
            return self.answer(200, {"changes": [], "cursor": 0, "more": False})
        if call == ("POST", "/sync/push"):
            return self.answer(200, {"results": [{"status": "ok", "version": 1} for _ in json.loads(raw)["writes"]]})
        self.answer(404, {"error": "not found"})

    def approval(self, mine, id, reply):
        if id in mine["ended"]:
            return self.answer(410, {"error": "this request has ended"})
        host = "chatgpt.com" if id.startswith("a") else "notes-helper.example"
        if self.command == "GET":
            return self.answer(200, {"id": id, "name": "ChatGPT", "host": host, "numbers": NUMBERS, "expiresAt": "2099-01-01T00:00:00Z"})
        mine["ended"].add(id)
        if reply["decision"] == "allow":
            if reply["number"] != RIGHT:
                return self.answer(409, {"error": "wrong number"})
            mine["agents"].append({"id": f"grant:{id}", "name": "ChatGPT", "access": reply["access"], "host": host, "createdAt": "2026-12-22T09:00:00Z"})
        self.answer(204)

    do_GET = do_POST = do_DELETE = do_PUT = handle_call

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Cloud).serve_forever()
