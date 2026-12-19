#!/usr/bin/env python3
"""A stand-in for APNs in CI: the test Kore Cloud (APNS_HOST) posts each push
to /3/device/<token> here, and this hands the payload to the simulator with
`xcrun simctl push`, so the Worker's own sender wakes the app.

    python3 ci/apns-stub.py <port> <simulator udid> <bundle id> <log file>
"""
import http.server, json, subprocess, sys, tempfile

port, device, bundle, log = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]


class Stub(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("content-length") or 0))
        token = self.path.rsplit("/", 1)[-1]
        headers = {k: self.headers.get(k) for k in ("apns-push-type", "apns-priority", "apns-topic")}
        ok = self.path.startswith("/3/device/") and self.headers.get("authorization", "").startswith("bearer ")
        if ok:
            with tempfile.NamedTemporaryFile("wb", suffix=".apns", delete=False) as f:
                f.write(body)
            ok = subprocess.run(["xcrun", "simctl", "push", device, bundle, f.name]).returncode == 0
        with open(log, "a") as out:
            out.write(json.dumps({"token": token, "headers": headers, "payload": json.loads(body or b"{}"), "delivered": ok}) + "\n")
        self.send_response(200 if ok else 500)
        self.send_header("apns-id", "00000000-0000-0000-0000-000000000000")
        self.end_headers()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", port), Stub).serve_forever()
