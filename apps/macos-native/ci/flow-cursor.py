"""Cursor for CursorFlowUITests: the test runner cannot start another
program, so this does what Cursor does once Kore is in its config. It runs the
command Settings wrote there, asks `kore mcp` for the word the flow typed until
the answer comes from the index the app keeps, and saves it as a note.

    python3 flow-cursor.py seed <vault>   the note, and a Cursor with a server of its own
    python3 flow-cursor.py run <vault>    waits for Kore in Cursor's config

Seeds only on CI: a person's Mac has a Cursor config of its own.
"""
import json
import os
import pathlib
import subprocess
import sys
import time

CONFIG = pathlib.Path.home() / ".cursor" / "mcp.json"
WORD = "marmaladeplan"
NOTE = "Cursor flow.md"
ANSWER = "Cursor answer.md"


def seed(vault: pathlib.Path) -> None:
    (vault / NOTE).write_text("# Cursor flow\n\nWhat Cursor should know.\n")
    if os.environ.get("CI") != "true":
        return
    CONFIG.parent.mkdir(exist_ok=True)
    CONFIG.write_text(json.dumps({"mcpServers": {"files": {"command": "npx", "args": ["files"]}}}))
    with open(os.environ["GITHUB_ENV"], "a") as env:
        env.write(f"TEST_RUNNER_KORE_UITEST_CURSOR_CONFIG={CONFIG}\n")


def ask(server: dict, vault: pathlib.Path) -> dict:
    """What `search` answers for the word, over the server's own stdio."""
    messages = [
        {"id": 0, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                                                     "clientInfo": {"name": "cursor", "version": "1"}}},
        {"method": "notifications/initialized"},
        {"id": 1, "method": "tools/call", "params": {"name": "search", "arguments": {"query": WORD}}},
    ]
    # The flows' vault is not this Mac's own, so the config's command is told which one it is.
    spoken = subprocess.run([server["command"], *server["args"]], env={**os.environ, "KORE_GRAPH": str(vault)},
                            input="".join(json.dumps({"jsonrpc": "2.0", **message}) + "\n" for message in messages),
                            capture_output=True, text=True, timeout=60, check=True)
    replies = [json.loads(line) for line in spoken.stdout.splitlines()]
    result = next(reply["result"] for reply in replies if reply.get("id") == 1)
    return json.loads(result["content"][0]["text"])


def run(vault: pathlib.Path) -> None:
    server = None
    while server is None:
        time.sleep(0.5)
        # No config on a Mac that was not seeded: nothing to wait for.
        server = json.loads(CONFIG.read_text())["mcpServers"].get("kore") if CONFIG.exists() else sys.exit()
    while True:
        try:
            # `fresh`: read from disk, because the index does not have it yet.
            hits = [hit["path"] for hit in ask(server, vault)["results"] if not hit.get("fresh")]
        except (subprocess.CalledProcessError, ValueError) as error:
            # The app has not written its first index yet.
            hits = []
            print(f"[e2e] cursor waits for the index: {error}", flush=True)
        if NOTE in hits:
            break
        time.sleep(2)
    (vault / ANSWER).write_text(f"# Cursor answer\n\nFound {WORD} in {', '.join(hits)}\n")
    print("[e2e] cursor found the note through the index", flush=True)


if __name__ == "__main__":
    {"seed": seed, "run": run}[sys.argv[1]](pathlib.Path(sys.argv[2]))
