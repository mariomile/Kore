"""Adds a hub note to a bench vault: 40 notes link to it, 220 only name it.

    python3 ci/seed-hub-note.py <vault>

Every word is made up. Its title is a plain word, so many notes name it
without a link and the list of unlinked mentions under it is full.
"""
import pathlib
import sys

LINKED, NAMED = 40, 220
FILLER = "The ferry leaves at noon and the gravel road is dry again. "


def main():
    folder = pathlib.Path(sys.argv[1]) / "Hub"
    folder.mkdir(parents=True, exist_ok=True)
    (folder / "Lantern.md").write_text("# Lantern\n\n" + "\n\n".join(f"Shelf {number}. {FILLER * 4}" for number in range(1, 31)) + "\n", "utf-8")
    for number in range(1, LINKED + 1):
        (folder / f"Linked {number:03}.md").write_text(f"# Linked {number:03}\n\n{FILLER}See [[Lantern]] for the rest. {FILLER}\n", "utf-8")
    for number in range(1, NAMED + 1):
        (folder / f"Named {number:03}.md").write_text(f"# Named {number:03}\n\n{FILLER * 3}The lantern was lit. {FILLER}\n", "utf-8")


main()
