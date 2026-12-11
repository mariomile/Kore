#!/usr/bin/env python3
"""The synthetic vault the organization review uses (KoreNativeUITests/
OrganizationTests, bench/screenshots/v24-*): types defined in `tags/` the way
Kore's core reads them (`kore: tag`, `icon:`, `folder:`, `properties:`),
folders linked to them, a typed note filed in the wrong folder, daily notes,
plain files, and pins in `.kore.json`. No real content.

    python3 bench/make-types-vault.py <empty dir>
"""
import datetime, json, os, sys

V = sys.argv[1]
t = datetime.date.today()
d = lambda n: (t + datetime.timedelta(days=n)).isoformat()

types = {
    "tags/project.md": """---
kore: tag
icon: icon:rocket
folder: Active/Projects/{title}
description: Work with an outcome and a date
properties:
  - name: Status
    key: status
    type: select
    options: [Planned, In progress, Done]
  - name: Owner
    key: owner
    type: relation
    target: person
  - name: Due
    key: due
    type: date
---
# Project
""",
    "tags/person.md": """---
kore: tag
icon: icon:user
folder: CRM/People
description: Someone you work with
properties:
  - name: Company
    key: company
    type: text
  - name: Role
    key: role
    type: text
  - name: Email
    key: email
    type: text
---
# Person
""",
    "tags/meeting.md": """---
kore: tag
icon: icon:users-two
folder: Meetings
properties:
  - name: Date
    key: date
    type: date
  - name: People
    key: people
    type: relation
    target: person
---
# Meeting
""",
    "tags/book.md": """---
kore: tag
icon: "📚"
folder: Knowledge/Books
properties:
  - name: Author
    key: author
    type: text
  - name: Rating
    key: rating
    type: number
---
# Book
""",
}

notes = {
    "Active/Projects/Atlas/Atlas.md": f"---\ntags: [project]\nstatus: In progress\nowner: \"[[Ada Lovelace]]\"\ndue: {d(9)}\n---\n# Atlas\n\nA new onboarding for small teams. #launch\n\n- [ ] Write the pricing page\n- [ ] Interview five customers\n",
    "Active/Projects/Harbor/Harbor.md": f"---\ntags: [project]\nstatus: Planned\ndue: {d(30)}\n---\n# Harbor\n\nMove the docs to the new site.\n",
    "Active/Projects/Garden/Garden.md": "---\ntags: [project]\nstatus: Done\nowner: \"[[Grace Hopper]]\"\n---\n# Garden\n\nRaised beds by the south wall. #home\n",
    "CRM/People/Ada Lovelace.md": "---\ntags: [person]\ncompany: Northwind\nrole: Design lead\n---\n# Ada Lovelace\n\nLeads design on [[Atlas]].\n",
    "CRM/People/Grace Hopper.md": "---\ntags: [person]\ncompany: Contoso\nrole: Mentor\nemail: grace@example.com\n---\n# Grace Hopper\n\nMonthly call.\n",
    "CRM/People/Alan Turing.md": "---\ntags: [person]\n---\n# Alan Turing\n\nMet at the conference.\n",
    "Meetings/Atlas kickoff.md": f"---\ntags: [meeting]\ndate: {d(-6)}\npeople: [\"[[Ada Lovelace]]\"]\n---\n# Atlas kickoff\n\nScope, owners, first milestone.\n",
    "Inbox/Weekly sync.md": f"---\ntags: [meeting, launch]\ndate: {d(-1)}\n---\n# Weekly sync\n\nFiled in the inbox; its home is Meetings.\n",
    "Inbox/Ideas for the weekend.md": "# Ideas for the weekend\n\n- Walk by the river\n- Try the new bakery\n",
    "Inbox/Recipes.md": "---\npinned: true\n---\n# Recipes\n\nPasta e ceci, risotto, focaccia. #food\n",
    "Knowledge/Books/Designing Data-Intensive Applications.md": "---\ntags: [book]\nauthor: Martin Kleppmann\nrating: 5\n---\n# Designing Data-Intensive Applications\n\nReplication, leaders and followers.\n",
    "Knowledge/Writing well.md": "# Writing well\n\nShort sentences. One idea per paragraph. #writing\n",
    f"daily/{d(0)}.md": "## Morning\nCoffee with [[Ada Lovelace]] about [[Atlas]].\n\n- [ ] Send the Atlas brief\n",
    f"daily/{d(-1)}.md": "- [ ] Call the bank\n",
}

for path, text in {**types, **notes}.items():
    full = os.path.join(V, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)

# A plain file, so "Show notes and files" has something to show.
os.makedirs(os.path.join(V, "Knowledge/Books"), exist_ok=True)
with open(os.path.join(V, "Knowledge/Books/reading-list.csv"), "w") as f:
    f.write("title,author\nDesigning Data-Intensive Applications,Martin Kleppmann\n")

with open(os.path.join(V, ".kore.json"), "w") as f:
    json.dump({"pinned": [{"folder": "daily", "label": "Daily"}, {"folder": "Active/Projects"}, {"type": "person"}, {"type": "project"}]}, f, indent=2)
    f.write("\n")

print(f"{len(types)} types, {len(notes)} notes in {V}")
