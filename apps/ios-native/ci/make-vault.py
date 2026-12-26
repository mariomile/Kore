#!/usr/bin/env python3
"""A small synthetic vault for CI screenshots: folders, tags, two types, daily notes with
tasks (one overdue, one due tomorrow), a private note. No real content."""
import datetime, os, pathlib, sys

import card_files

root = sys.argv[1]
today = datetime.date.today()
iso = lambda d: d.isoformat()
day = lambda n: today + datetime.timedelta(days=n)

notes = {
    f"daily/{iso(today)}.md": f"## Morning\nCoffee with [[Ada Lovelace]] about [[Project Atlas]].\n\n- [ ] Send the Atlas brief to the team\n- [ ] Book the dentist\n- [x] Review the budget\n\n## Notes\nThe launch moved to Friday. #atlas\n",
    f"daily/{iso(day(-1))}.md": f"- [ ] Call the bank\n- [ ] Read [[Designing Data-Intensive Applications]]\n",
    f"daily/{iso(day(-3))}.md": f"- [ ] Renew the passport [[{iso(day(-2))}]]\n",
    "Projects/Project Atlas.md": f"---\ntags: [project]\n---\n# Project Atlas\n\nA new onboarding for small teams. #project #atlas\n\n## Next\n- [ ] Write the pricing page [[{iso(day(1))}]]\n- [ ] Interview five customers [[{iso(day(4))}]]\n\nOwner: [[Ada Lovelace]]\n",
    "Input/Videos/Workshop tour.md": "# Workshop tour\n\nA walk through the shed.\n",
    "Input/Clippings/Basil.md": "# Basil\n\nPinch the tops, keep it warm.\n",
    "Projects/Garden.md": "# Garden\n\nRaised beds by the south wall. Tomatoes, basil, chard. #home\n\n- [ ] Order the soil\n",
    "People/Ada Lovelace.md": "---\ntags: [person]\n---\n# Ada Lovelace\n\n- Type: #person\n\nLeads design on [[Project Atlas]]. Likes short meetings.\n",
    "People/Grace Hopper.md": "---\ntags: [person]\n---\n# Grace Hopper\n\n- Type: #person\n\nMentor. Monthly call.\n",
    "Knowledge/Designing Data-Intensive Applications.md": "# Designing Data-Intensive Applications\n\nNotes on chapter 5: replication, leaders and followers. #book\n",
    "Knowledge/Writing well.md": "# Writing well\n\nShort sentences. One idea per paragraph. Cut every word that does no work. #writing\n",
    "Inbox/Ideas for the weekend.md": "# Ideas for the weekend\n\n- Walk by the river\n- Try the new bakery\n",
    "Inbox/Recipes.md": "---\npinned: true\n---\n# Recipes\n\nPasta e ceci, risotto alla milanese, focaccia. #food\n",
    # Two types, so search rows can name them (folder · type).
    "tags/project.md": "---\nkore: tag\n---\n# Project\n",
    "tags/person.md": "---\nkore: tag\n---\n# Person\n",
    "Journal.md": "---\nprivate: true\n---\n# Journal\n\nPrivate thoughts stay on the phone.\n",
}
# First, so the notes below stay the newest (FileCardTests).
card_files.write(pathlib.Path(root) / "Card flow")
for path, text in notes.items():
    full = os.path.join(root, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)
print(f"{len(notes)} notes in {root}")
