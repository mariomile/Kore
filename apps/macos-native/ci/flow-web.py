"""What the flows need from the web, on this machine: a model that speaks the
OpenAI chat protocol (OwnAgentsFlowUITests), two pages (PagesParityFlowUITests)
and a GitHub with one repository (VaultCareFlowUITests), a public one.

    python3 ci/flow-web.py <port>

The model answers every question by using the vault's memory tools, one a turn,
then says it is done. Never a real provider or key.
"""
import datetime
import http.server
import json
import sys

HARBOUR = "Memoryflow harbour.md"
DUE = (datetime.date.today() + datetime.timedelta(days=7)).isoformat()
TOOLS = [
    ("remember", {"text": "The memoryflow pilot is called Vesna", "source": "chat", "target": HARBOUR}),
    ("open_loop", {"title": "Memoryflow buoy to repaint", "due": DUE}),
    ("record_decision", {"title": "Memoryflow night landings", "decision": "No memoryflow landings after ten"}),
    ("forget", {"text": "memoryflow siren", "target": HARBOUR}),
]
PAGES = {
    "/tide": ("Tideflow title", '<p>Tideflow page, served here.</p><p><a href="/next">Next tide</a></p>'),
    "/next": ("Tideflow next", "<p>Tideflow second page.</p>"),
}
GITHUB = {
    "/api/user": {"login": "octoflow"},
    "/api/repos/octoflow/harbour-notes": {"full_name": "octoflow/harbour-notes", "private": False, "default_branch": "main"},
}


def turn(messages: list) -> tuple[dict, str]:
    """What the model says next: the first tool not used since the last question."""
    asked = max(at for at, message in enumerate(messages) if message["role"] == "user")
    used = sum(message["role"] == "tool" for message in messages[asked:])
    if used == len(TOOLS):
        return {"content": "Memoryflow is all kept."}, "stop"
    name, given = TOOLS[used]
    call = {"index": 0, "id": f"call_{used}", "type": "function", "function": {"name": name, "arguments": json.dumps(given)}}
    return {"tool_calls": [call]}, "tool_calls"


class Web(http.server.BaseHTTPRequestHandler):
    def answer(self, kind: str, body: str, status: int = 200) -> None:
        data = body.encode()
        self.send_response(status)
        self.send_header("content-type", kind)
        self.send_header("content-length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path in PAGES:
            title, body = PAGES[self.path]
            return self.answer("text/html; charset=utf-8", f"<!doctype html><title>{title}</title><body>{body}</body>")
        if self.path.startswith("/api/"):
            known = self.headers["authorization"] == "Bearer github_pat_flow"
            return self.answer("application/json", json.dumps(GITHUB.get(self.path, {})), 401 if not known else 200 if self.path in GITHUB else 404)
        if self.path == "/v1/models":
            return self.answer("application/json", json.dumps({"data": [{"id": "local-model"}]}))
        self.answer("text/plain", "not found", 404)

    def do_POST(self):
        asked = json.loads(self.rfile.read(int(self.headers["content-length"])))
        if self.path != "/v1/chat/completions":
            return self.answer("text/plain", "not found", 404)
        delta, reason = turn(asked["messages"])
        lines = [{"choices": [{"index": 0, "delta": delta}]}, {"choices": [{"index": 0, "delta": {}, "finish_reason": reason}]}]
        self.answer("text/event-stream", "".join(f"data: {json.dumps(line)}\n\n" for line in lines) + "data: [DONE]\n\n")

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), Web).serve_forever()
