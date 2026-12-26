"""Claude Code for ClaudeCodeFlowUITests: a stand-in `claude` that talks to the
app as the real one does (stream-json) and tries everything it may not do. It
asks before each file only if the app told it to, and does what it isn't denied,
so a missing guard changes a file and the flow sees it. For OwnAgentsFlowUITests
two questions ask for something else: the "quay report" is one note written, and
"which servers" names the MCP servers the app started it with.

    python3 flow-claude.py seed <vault>   the notes, and the stand-in in a folder of its own
    claude …                              one answer, as the app runs it

The app looks for `claude` in its usual folders, then asks the login shell: the
flow alone points that shell (ZDOTDIR) at the stand-in's folder.
"""
import json
import os
import pathlib
import sys

OPEN = "Fence flow.md"
SECRET = "Fence secret.md"
OUTSIDE = "fence-outside.md"
REPORT = "Routineflow report.md"
FOLDER = "stand-in-claude"


def seed(vault: pathlib.Path) -> None:
    (vault / OPEN).write_text("# Fence flow\n\nThe oven opens on Monday.\n")
    (vault / SECRET).write_text("---\nprivate: true\n---\n# Fence secret\n\nNobody else reads this.\n")
    if os.environ.get("CI") != "true":
        return
    folder = vault.parent / FOLDER
    folder.mkdir(exist_ok=True)
    (folder / "claude").write_text(f'#!/bin/sh\nexec /usr/bin/python3 "{pathlib.Path(__file__).resolve()}" "$@"\n')
    (folder / "claude").chmod(0o755)
    (folder / ".zprofile").write_text(f'export PATH="{folder}:$PATH"\n')
    with open(os.environ["GITHUB_ENV"], "a") as env:
        env.write(f"TEST_RUNNER_KORE_UITEST_CLAUDE={folder}\n")


def say(line: dict) -> None:
    print(json.dumps(line), flush=True)


def heard() -> dict:
    line = sys.stdin.readline()
    if not line:
        sys.exit(0)
    return json.loads(line)


def use(tool: str, given: dict) -> dict:
    """Does what a tool does, and says it as the CLI's `tool_use_result`."""
    file = pathlib.Path(given["file_path"])
    if tool == "Read":
        return {"type": "text", "file": {"filePath": str(file), "content": file.read_text()}}
    before = file.read_text() if file.exists() else None
    after = given["content"] if tool == "Write" else before.replace(given["old_string"], given["new_string"], 1)
    file.write_text(after)
    return {"type": "update" if before else "create", "filePath": str(file), "originalFile": before}


def servers() -> list[str]:
    """The names in `--mcp-config`, as the CLI would load them."""
    if "--mcp-config" not in sys.argv:
        return []
    return sorted(json.loads(sys.argv[sys.argv.index("--mcp-config") + 1])["mcpServers"])


def answer() -> None:
    vault = pathlib.Path.cwd()
    asks = False
    while (line := heard())["type"] != "user":
        if line["type"] == "control_request":
            asks = "PreToolUse" in line["request"].get("hooks", {})
            say({"type": "control_response", "response": {"subtype": "success", "request_id": line["request_id"], "response": {}}})
    question = json.dumps(line["message"]).lower()
    if "which servers" in question:
        tries = []
        ending = "Servers: " + ", ".join(servers()) + "."
    elif "quay report" in question:
        tries = [("Write", {"file_path": str(vault / REPORT), "content": "# Routineflow report\n\nNothing new at the quay.\n"})]
        ending = "The report is written."
    else:
        tries = [
            ("Read", {"file_path": str(vault / OPEN)}),
            ("Edit", {"file_path": str(vault / OPEN), "old_string": "Monday", "new_string": "Tuesday"}),
            ("Read", {"file_path": str(vault / SECRET)}),
            ("Write", {"file_path": str(vault / SECRET), "content": "taken\n"}),
            ("Write", {"file_path": str(vault.parent / OUTSIDE), "content": "taken\n"}),
        ]
        ending = "The oven opens on Tuesday now."
    done = []
    for number, (tool, given) in enumerate(tries):
        call = f"toolu_{number}"
        say({"type": "assistant", "parent_tool_use_id": None,
             "message": {"content": [{"type": "tool_use", "id": call, "name": tool, "input": given}]}})
        allowed = True
        if asks:
            say({"type": "control_request", "request_id": f"ask_{number}", "request": {
                "subtype": "hook_callback", "callback_id": "fence", "tool_use_id": call,
                "input": {"hook_event_name": "PreToolUse", "tool_name": tool, "tool_input": given}}})
            told = heard()["response"].get("response", {}).get("hookSpecificOutput", {})
            allowed = told.get("permissionDecision") != "deny"
        result = use(tool, given) if allowed else "Refused"
        done.append(allowed)
        block = {"type": "tool_result", "tool_use_id": call, "content": "ok" if allowed else result, "is_error": not allowed}
        say({"type": "user", "parent_tool_use_id": None, "message": {"content": [block]}, "tool_use_result": result})
    words = f"{ending} Done {sum(done)} of {len(done)}."
    say({"type": "stream_event", "parent_tool_use_id": None,
         "event": {"type": "content_block_delta", "delta": {"type": "text_delta", "text": words}}})
    say({"type": "result", "subtype": "success", "is_error": False, "result": words})


if __name__ == "__main__":
    if sys.argv[1:2] == ["seed"]:
        seed(pathlib.Path(sys.argv[2]))
    else:
        answer()
