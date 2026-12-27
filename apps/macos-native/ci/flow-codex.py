"""Codex for OwnAgentsFlowUITests: a stand-in `codex app-server` that speaks the
JSON-RPC the app expects, changes one note and says so.

    python3 flow-codex.py seed <vault>   the note, and the stand-in in a folder of its own
    codex app-server …                   one session, as the app runs it

Found like the stand-in of flow-claude.py: only this flow points the login shell
(ZDOTDIR) at its folder.
"""
import json
import os
import pathlib
import sys

NOTE = "Codexflow note.md"
FOLDER = "stand-in-codex"


def seed(vault: pathlib.Path) -> None:
    (vault / NOTE).write_text("# Codexflow note\n\nThe crane is checked on Monday.\n")
    if os.environ.get("CI") != "true":
        return
    folder = vault.parent / FOLDER
    folder.mkdir(exist_ok=True)
    (folder / "codex").write_text(f'#!/bin/sh\nexec /usr/bin/python3 "{pathlib.Path(__file__).resolve()}" "$@"\n')
    (folder / "codex").chmod(0o755)
    (folder / ".zprofile").write_text(f'export PATH="{folder}:$PATH"\n')
    with open(os.environ["GITHUB_ENV"], "a") as env:
        env.write(f"TEST_RUNNER_KORE_UITEST_CODEX={folder}\n")


def say(line: dict) -> None:
    print(json.dumps(line), flush=True)


def serve() -> None:
    for line in sys.stdin:
        call = json.loads(line)
        if call["method"] == "initialize":
            say({"id": call["id"], "result": {}})
        elif call["method"] == "thread/start":
            say({"id": call["id"], "result": {"thread": {"id": "flow"}}})
        elif call["method"] == "turn/start":
            say({"id": call["id"], "result": {}})
            change()
            say({"method": "item/agentMessage/delta", "params": {"delta": "The crane is checked on Tuesday now."}})
            say({"method": "turn/completed", "params": {"turn": {"status": "completed"}}})


def change() -> None:
    note = pathlib.Path.cwd() / NOTE
    item = {"type": "fileChange", "id": "change", "status": "inProgress", "changes": [{"path": str(note)}]}
    say({"method": "item/started", "params": {"item": item}})
    note.write_text(note.read_text().replace("Monday", "Tuesday"))
    say({"method": "item/completed", "params": {"item": item | {"status": "completed"}}})


if __name__ == "__main__":
    if sys.argv[1:2] == ["seed"]:
        seed(pathlib.Path(sys.argv[2]))
    elif sys.argv[1:2] == ["app-server"]:
        serve()
