#!/usr/bin/env python3
"""A vault for the search-ranking flow (RankTests, Mac SearchFlowUITests): a long
Readwise highlights note that quotes a sentence near its end, a short summary note
with the same title in another folder, and six short notes that hold the same
common words apart. No real content beyond one public book quote."""
import os, sys

root = sys.argv[1]
filler = "\n\n".join(f"- Highlight {n} about wealth, leverage and judgment, and the long game. (Location {n})" for n in range(1, 401))
notes = {
    "Input/Readwise/Books/The Almanack.md": f"# The Almanack\n\n## Highlights\n\n{filler}\n\n- Health, love, and your mission, in that order. Nothing else matters. (Location 2228)\n",
    "Input/Books/The Almanack.md": "# The Almanack\n\nA summary of the book: wealth, judgment, happiness.\n",
}
for n in range(1, 7):
    notes[f"Journal/Day {n}.md"] = f"# Day {n}\n\nHealth first, and then your love. My mission today: ship. Nothing else? It matters.\n"
for path, text in notes.items():
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)
print(f"{len(notes)} notes in {root}")
