"""An agent for AgentLiveFlowUITests and MovedPagesFlowUITests: the test runner cannot write the vault,
so a word typed in a note on the real app sets this off. It writes the note
and logs it to .kore/agent-activity.jsonl exactly as `kore mcp` does
(apps/cli), then takes its log away: the next test starts with no agent.

    python3 flow-agent.py seed <vault>   the notes the flows open
    python3 flow-agent.py run <vault>    waits for the word in each
"""
import json
import os
import pathlib
import sys
import time

GO = "agentgo"
SHOWN = "Agentshown flow.md"
PASSAGE = "Ship to **ten teams** first."
WRITES = ("Agentink flow.md", "Agentdark flow.md")
ASKS = {"Agentask flow.md": SHOWN}
# The note with the word, and the open one it makes the agent delete.
DELETES = {"Agentdelete flow.md": "Bin flow/Movedflow anchor.md"}
ADDED = "\n- Ask Giulia for the logos\n- Book the demo room\n"


def seed(vault: pathlib.Path) -> None:
    for name in WRITES:
        (vault / name).write_text(f"# {name[:-3]}\n\nThe launch plan.\n\n- Beta on Friday\n")
    for name in ASKS:
        (vault / name).write_text(f"# {name[:-3]}\n\nWhat to do first.\n")
    for name in DELETES:
        (vault / name).write_text(f"# {name[:-3]}\n\nWhat goes.\n")
    before = "\n\n".join(f"Background paragraph {n} of the plan." for n in range(1, 41))
    after = "\n\n".join(f"Later paragraph {n} of the plan." for n in range(1, 21))
    (vault / SHOWN).write_text(f"# {SHOWN[:-3]}\n\n{before}\n\n{PASSAGE}\n\n{after}\n")


def log(vault: pathlib.Path, **event) -> None:
    line = {"agent": "Claude Code", "at": int(time.time() * 1000), "client": "claude-code", **event}
    path = vault / ".kore" / "agent-activity.jsonl"
    path.parent.mkdir(exist_ok=True)
    with path.open("a") as out:
        out.write(json.dumps(line, sort_keys=True, separators=(",", ":")) + "\n")


def write(vault: pathlib.Path, name: str) -> None:
    note = vault / name
    text = note.read_text()
    last = text.rstrip("\n").rsplit("\n", 1)[-1] + "\n"
    temporary = vault / ".kore" / "flow-agent.tmp"
    temporary.parent.mkdir(exist_ok=True)
    temporary.write_text(text.rstrip("\n") + "\n" + ADDED)
    os.replace(temporary, note)
    log(vault, kind="write", path=name, added=ADDED, removed="", contextBefore=last, contextAfter="", created=False)


def run(vault: pathlib.Path) -> None:
    waiting = set(WRITES) | set(ASKS) | set(DELETES)
    while waiting:
        for name in sorted(waiting):
            if GO not in (vault / name).read_text():
                continue
            waiting.discard(name)
            if name in DELETES:
                (vault / DELETES[name]).unlink()
                print(f"[agent] {name}", flush=True)
                continue
            if name in ASKS:
                log(vault, kind="show", path=ASKS[name], title=ASKS[name][:-3], passages=[PASSAGE])
            else:
                write(vault, name)
            print(f"[agent] {name}", flush=True)
            time.sleep(10)
            (vault / ".kore" / "agent-activity.jsonl").unlink()
        time.sleep(0.3)


if __name__ == "__main__":
    {"seed": seed, "run": run}[sys.argv[1]](pathlib.Path(sys.argv[2]))
