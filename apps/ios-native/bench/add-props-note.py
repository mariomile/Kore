#!/usr/bin/env python3
"""Adds a note with many properties, empty fields, a long body and backlinks
to a synthetic vault (run after make-types-vault.py). Used to reproduce the
note page layout on the properties panel: nothing may move after first paint.

    python3 bench/add-props-note.py <vault>
"""
import os, sys

vault = sys.argv[1]
folder = os.path.join(vault, "Active", "Projects", "Lisbon Flat")
os.makedirs(folder, exist_ok=True)
body = "\n".join(
    f"- Point {i}: a long line about the flat search, the budget, the areas and the contract terms, written to wrap across lines."
    for i in range(1, 40)
)
open(os.path.join(folder, "Lisbon Flat.md"), "w").write(f"""---
tags: [project, domain/places]
status: In progress
role: personal
description: Looking for a two-room flat to rent long term in Lisbon, with requirements, budget and areas, followed by the Lisbon agent
project: Lisbon Flat
last_updated: 2026-12-01
created_by: lisbon-agent
owner:
due:
budget:
---
# Lisbon Flat

> Find a two-room flat in Lisbon to rent long term, within budget, in one of the preferred areas.

## Brief

{body}

## Areas

- Alfama
- Graça
- Campo de Ourique
""")
for name in ("Flat viewing", "Budget review"):
    open(os.path.join(vault, "Inbox", f"{name}.md"), "w").write(f"# {name}\n\nNotes for [[Lisbon Flat]].\n")
