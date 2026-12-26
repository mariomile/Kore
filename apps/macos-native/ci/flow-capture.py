"""The Chrome extension's host for CaptureFlowUITests: the test runner cannot
write the vault, so a word typed in a note on the real app sets this off. It
spools one page into `.kore/inbox` as `kore-capture-host` does: written whole
under a temporary name, then renamed into place.

    python3 flow-capture.py seed <vault>   the note the flow types in
    python3 flow-capture.py run <vault>    waits for the word
"""
import datetime
import json
import os
import pathlib
import sys
import time
import uuid

GO = "capturego"
NOTE = "Capture flow.md"


def seed(vault: pathlib.Path) -> None:
    (vault / NOTE).write_text("# Capture flow\n\nSaving a page.\n")


def run(vault: pathlib.Path) -> None:
    while GO not in (vault / NOTE).read_text():
        time.sleep(0.3)
    name = str(uuid.uuid4())
    now = datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z")
    envelope = {"version": 1, "id": name, "url": "https://example.com/capture-flow", "title": "Capture flow page",
                "capturedAt": now, "source": "extension"}
    inbox = vault / ".kore" / "inbox"
    inbox.mkdir(parents=True, exist_ok=True)
    temporary = inbox / f".tmp-{name}"
    temporary.write_text(json.dumps(envelope))
    os.replace(temporary, inbox / f"{name}.json")
    print("[e2e] capture spooled", flush=True)


if __name__ == "__main__":
    {"seed": seed, "run": run}[sys.argv[1]](pathlib.Path(sys.argv[2]))
