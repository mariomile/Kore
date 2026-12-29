"""Adds a long note, 65 notes that link to it and a short one to a bench vault.

    python3 ci/seed-long-note.py <vault>

About 44,000 characters: headings, long bullets, tasks, a table and many inline
marks, so TextKit guesses the height of most of it. Every word is made up.
"""
import pathlib
import random
import sys

WORDS = ("harbour tide lantern gravel orchard ferry copper meadow signal ladder pebble window river cedar "
         "basket thunder paper candle bridge winter saddle kettle marble anchor of the and with under past").split()
SOURCES = 65
pick = random.Random(28)


def words(size):
    text = ""
    while len(text) < size:
        text += pick.choice(WORDS) + " "
    return text.strip()


def marked(size):
    """A line of about `size` characters with a link, bold and code in it."""
    marks = [f"[[Source {pick.randint(1, SOURCES):02}]]", f"**{words(12)}**", f"`{words(5)}`"]
    marks = pick.sample(marks, pick.randint(0, 3))
    return " ".join([words(size // (len(marks) + 1))] + [f"{mark} {words(size // (len(marks) + 1))}" for mark in marks])


def section(number):
    yield f"## {words(20)}"
    yield marked(pick.randint(120, 500))
    bullets = [f"- {marked(pick.randint(50, 200 + 30 * number))}" for _ in range(8)]
    tasks = [f"- [{pick.choice(' x')}] {marked(pick.randint(40, 160))}" for _ in range(3)]
    yield "\n".join(bullets)
    yield "\n".join(tasks)
    if number == 4:
        rows = [f"| {words(12)} | {marked(120)} | {words(20)} |" for _ in range(8)]
        yield "\n".join(["| One | Two | Three |", "| --- | --- | --- |"] + rows)


def main():
    folder = pathlib.Path(sys.argv[1]) / "Long"
    folder.mkdir(parents=True, exist_ok=True)
    parts = ["# Harbour log"] + [part for number in range(1, 19) for part in section(number)]
    (folder / "Harbour log.md").write_text("---\nstatus: live\narea: writing\n---\n" + "\n\n".join(parts) + "\n", "utf-8")
    for number in range(1, SOURCES + 1):
        lines = [f"- {words(60)} [[Harbour log]] {words(60)}" for _ in range(pick.choice([1, 1, 2, 4]))]
        (folder / f"Source {number:02}.md").write_text(f"# Source {number:02}\n\n" + "\n\n".join(lines) + "\n", "utf-8")
    (folder / "Short note.md").write_text("# Short note\n\n" + "\n\n".join(words(300) for _ in range(20)) + "\n", "utf-8")


main()
