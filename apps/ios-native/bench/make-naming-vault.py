#!/usr/bin/env python3
"""A synthetic Obsidian vault for Kore #872 naming (screenshots v25-naming-*):
two CVs that open with the same `# Ada Lovelace`, two `Meetings` notes in
different folders, and `.obsidian/app.json` so the vault names files after
titles. Usage: python3 bench/make-naming-vault.py <dir>"""
import os, sys

root = sys.argv[1]
notes = {
    ".obsidian/app.json": "{}\n",
    "CVs/CV Atlas.md": "# Ada Lovelace\n\nAnalyst. Wrote the first program for the Analytical Engine.\n\n## Experience\n\n- Atlas Labs, research lead\n- Garden Works, engineer\n",
    "CVs/CV Garden.md": "# Ada Lovelace\n\nShorter version for Garden Works.\n",
    "Acme/Meetings.md": "# Meetings\n\nWeekly sync with the Acme team.\n",
    "Globex/Meetings.md": "# Meetings\n\nMonthly review with Globex.\n",
    "Reading list.md": "---\ntitle: Books to read\n---\n# Reading list\n\n- Dune\n- The Left Hand of Darkness\n",
    "Garden plan.md": "# Garden plan\n\nTomatoes on the left, herbs by the door.\n",
    # No # line at all: the page draws the file's name as the title.
    "Calls/Weekly sync.md": "Notes from the call. Ship the beta on Friday.\n\n- [ ] Send the invite list\n",
}
for path, text in notes.items():
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)
print(f"{len(notes)} files in {root}")
