#!/usr/bin/env python3
"""A local stand-in for the parts of GitHub's API the native sync and "Open
from GitHub" use (bench/sync, next to merge-check.swift). The app talks to it
when launched with `-KoreGitHubAPI http://127.0.0.1:PORT` (the sync only in
Debug builds).

    python3 mock-remote.py 8765 [--seed]

State is in memory: one user (`mario-test`), repositories created through
POST /api/user/repos, and a Git Data store (blobs, flat trees, commits, refs).
`--seed` starts with the repo `mario-test/notes` holding two notes, so the
first sync downloads, and with a private `kore/atlas` and a public `open/notes`
to open as vaults. GET /__state shows what the "remote" holds.
"""
import base64, hashlib, io, json, socketserver, sys, tarfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

USER = "mario-test"
TOKEN = "ghp_mocktoken"
repos = {}     # "owner/name" -> {"private":bool,"branch":"main","refs":{},"blobs":{},"trees":{},"commits":{}}
device_polls = {"n": 0}


def sha1(kind, data):
    return hashlib.sha1(f"{kind} {len(data)}\0".encode() + data).hexdigest()


def new_repo(name, private=True, owner=USER):
    r = {"private": private, "branch": "main", "refs": {}, "blobs": {}, "trees": {}, "commits": {}}
    repos[f"{owner}/{name}"] = r
    return r


def put_blob(r, data):
    s = sha1("blob", data)
    r["blobs"][s] = data
    return s


def put_tree(r, files):
    s = hashlib.sha1(json.dumps(sorted(files.items())).encode()).hexdigest()
    r["trees"][s] = dict(files)
    return s


def put_commit(r, tree, parents, message):
    s = hashlib.sha1(json.dumps([tree, parents, message, len(r["commits"])]).encode()).hexdigest()
    r["commits"][s] = {"tree": tree, "parents": parents, "message": message}
    return s


def seed():
    for r in [new_repo("notes"), new_repo("atlas", owner="kore"), new_repo("notes", private=False, owner="open")]:
        files = {
            "Welcome.md": put_blob(r, b"# Welcome\n\nFrom GitHub.\n"),
            "Ideas/Sync.md": put_blob(r, b"# Sync ideas\n\n- one\n- two\n"),
        }
        c = put_commit(r, put_tree(r, {p: ("100644", s) for p, s in files.items()}), [], "Start")
        r["refs"]["main"] = c


def tarball(r, folder):
    """The branch's files as GitHub sends them: a .tar.gz, inside one folder."""
    out = io.BytesIO()
    with tarfile.open(fileobj=out, mode="w:gz") as tar:
        for path, (_, s) in r["trees"][r["commits"][r["refs"]["main"]]["tree"]].items():
            entry = tarfile.TarInfo(f"{folder}/{path}")
            entry.size = len(r["blobs"][s])
            tar.addfile(entry, io.BytesIO(r["blobs"][s]))
    return out.getvalue()


class H(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        # http.server passes the request line, then the status it answers.
        status = args[1] if len(args) > 1 else ""
        sys.stderr.write("%s %s %s %s\n" % (self.log_date_time_string(), self.command, self.path, status))
        sys.stderr.flush()

    def send(self, code, body):
        self.send_bytes(code, json.dumps(body).encode(), "application/json")

    def send_bytes(self, code, data, kind):
        self.send_response(code)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        if not raw:
            return {}
        try:
            return json.loads(raw)
        except ValueError:
            return {}

    def authed(self):
        if self.headers.get("Authorization", "") in (f"Bearer {TOKEN}", f"token {TOKEN}", "Bearer ghu_mockapp"):
            return True
        self.send(401, {"message": "Bad credentials"})
        return False

    def do_GET(self): self.route("GET")
    def do_POST(self): self.route("POST")
    def do_PATCH(self): self.route("PATCH")
    def do_PUT(self): self.route("PUT")

    def route(self, method):
        path = self.path.split("?")[0]
        if path.startswith("/repos/"):  # opening a vault asks without /api in front
            path = "/api" + path
        if path == "/__state":
            return self.send(200, {k: {"refs": v["refs"], "files": {p: base64.b64encode(v["blobs"][s]).decode()
                                       for p, (m, s) in v["trees"][v["commits"][v["refs"]["main"]]["tree"]].items()} if v["refs"] else {},
                                       "commits": len(v["commits"])} for k, v in repos.items()})
        if path == "/__wipe":  # another device deleted every note but one
            r = repos[f"{USER}/notes"]
            tree = put_tree(r, {"Welcome.md": ("100644", put_blob(r, b"# Welcome\n"))})
            r["refs"]["main"] = put_commit(r, tree, [r["refs"]["main"]], "Wipe")
            return self.send(200, {})
        if path.startswith("/web/login/device/code"):
            return self.send(200, {"device_code": "dev123", "user_code": "WXYZ-1234", "verification_uri": "https://github.com/login/device",
                                   "expires_in": 900, "interval": 1})
        if path.startswith("/web/login/oauth/access_token"):
            b = self.body()
            if b.get("grant_type") == "refresh_token":
                return self.send(200, {"access_token": "ghu_mockapp", "refresh_token": "r2", "expires_in": 28800})
            device_polls["n"] += 1
            if device_polls["n"] < 3:
                return self.send(200, {"error": "authorization_pending"})
            return self.send(200, {"access_token": "ghu_mockapp", "refresh_token": "r1", "expires_in": 28800})
        if not path.startswith("/api/") or not self.authed():
            return None if path.startswith("/api/") else self.send(404, {"message": "Not Found"})
        p = path[4:]
        if p == "/user":
            return self.send(200, {"login": USER})
        if p == "/user/repos" and method == "POST":
            b = self.body()
            if f"{USER}/{b['name']}" in repos:
                return self.send(422, {"message": "name already exists on this account"})
            new_repo(b["name"], b.get("private", True))
            return self.send(201, self.repo_json(f"{USER}/{b['name']}"))
        parts = p.strip("/").split("/")
        if parts[0] != "repos" or len(parts) < 3:
            return self.send(404, {"message": "Not Found"})
        key = f"{parts[1]}/{parts[2]}"
        r = repos.get(key)
        if r is None:
            return self.send(404, {"message": "Not Found"})
        rest = parts[3:]
        if not rest:
            return self.send(200, self.repo_json(key))
        if rest[0] == "tarball":
            return self.send_bytes(200, tarball(r, key.replace("/", "-") + "-start"), "application/x-gzip")
        if rest[0] == "contents" and method == "PUT":
            b = self.body()
            blob = put_blob(r, base64.b64decode(b["content"]))
            tree = put_tree(r, {"/".join(rest[1:]): ("100644", blob)})
            r["refs"]["main"] = put_commit(r, tree, [], b.get("message", ""))
            return self.send(201, {"commit": {"sha": r["refs"]["main"]}})
        if rest[0] != "git":
            return self.send(404, {"message": "Not Found"})
        kind, tail = rest[1], rest[2:]
        if kind == "ref" and tail[0] == "heads":
            sha = r["refs"].get(tail[1])
            return self.send(200, {"object": {"sha": sha}}) if sha else self.send(409, {"message": "Git Repository is empty."})
        if kind == "commits" and method == "GET":
            c = r["commits"].get(tail[0])
            return self.send(200, {"sha": tail[0], "tree": {"sha": c["tree"]}}) if c else self.send(404, {"message": "Not Found"})
        if kind == "commits" and method == "POST":
            b = self.body()
            return self.send(201, {"sha": put_commit(r, b["tree"], b["parents"], b["message"])})
        if kind == "trees" and method == "GET":
            t = r["trees"].get(tail[0])
            if t is None:
                return self.send(404, {"message": "Not Found"})
            entries = [{"path": q, "mode": m, "type": "blob", "sha": s, "size": len(r["blobs"][s])} for q, (m, s) in sorted(t.items())]
            return self.send(200, {"sha": tail[0], "tree": entries, "truncated": False})
        if kind == "trees" and method == "POST":
            b = self.body()
            files = dict(r["trees"][b["base_tree"]])
            for e in b["tree"]:
                if e["sha"] is None:
                    files.pop(e["path"], None)
                else:
                    files[e["path"]] = (e["mode"], e["sha"])
            return self.send(201, {"sha": put_tree(r, files)})
        if kind == "blobs" and method == "GET":
            data = r["blobs"].get(tail[0])
            return self.send(200, {"content": base64.b64encode(data).decode(), "encoding": "base64"}) if data is not None else self.send(404, {"message": "Not Found"})
        if kind == "blobs" and method == "POST":
            b = self.body()
            return self.send(201, {"sha": put_blob(r, base64.b64decode(b["content"]))})
        if kind == "refs" and method == "PATCH":
            b = self.body()
            branch = tail[1]
            old = r["refs"].get(branch)
            if old is not None and not b.get("force"):
                # a fast-forward only: the new commit must descend from the old one
                seen, stack = set(), [b["sha"]]
                while stack:
                    c = stack.pop()
                    if c == old:
                        break
                    if c in seen or c not in r["commits"]:
                        continue
                    seen.add(c)
                    stack += r["commits"][c]["parents"]
                else:
                    return self.send(422, {"message": "Update is not a fast forward"})
            r["refs"][branch] = b["sha"]
            return self.send(200, {"object": {"sha": b["sha"]}})
        return self.send(404, {"message": "Not Found"})

    def repo_json(self, key):
        r = repos[key]
        return {"full_name": key, "private": r["private"], "default_branch": r["branch"]}


class Server(ThreadingHTTPServer):
    """Listens at once. HTTPServer looks the Mac's own name up between taking
    the port and listening on it: half a minute where no DNS answers, in which
    a connection is neither taken nor refused."""

    def server_bind(self):
        socketserver.TCPServer.server_bind(self)


if __name__ == "__main__":
    if "--seed" in sys.argv:
        seed()
    Server(("127.0.0.1", int(sys.argv[1])), H).serve_forever()
