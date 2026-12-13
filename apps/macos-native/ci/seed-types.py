# CI only: adds a "project" type (fields + two saved views) to the synthetic vault, for the collection shots.
import sys, json, pathlib, re
TAG = """---
kore: tag
icon: 🚀
folder: Projects
properties:
  - key: status
    name: Status
    type: status
    options: [Planning, Active, Done]
  - key: priority
    name: Priority
    type: select
    options: [Low, Medium, High]
  - key: owner
    name: Owner
    type: relation
    target: person
  - key: due
    name: Due
    type: date
  - key: shipped
    name: Shipped
    type: checkbox
views:
  - id: all
    name: All projects
    view: table
  - id: board
    name: By status
    view: board
    group: status
---
# Project
"""
NOTES = {
  "Projects/Project Atlas.md": ("Active", "High", "[[Ada Lovelace]]", "2026-12-20", "false"),
  "Projects/Garden.md": ("Planning", "Low", "[[Grace Hopper]]", "2027-01-15", "false"),
  "Projects/Orbit.md": ("Active", "Medium", "[[Grace Hopper]]", "2026-12-30", "false"),
  "Projects/Lighthouse.md": ("Done", "High", "[[Ada Lovelace]]", "2026-11-28", "true"),
  "Projects/Compass.md": ("Planning", "Medium", "[[Ada Lovelace]]", "2027-02-02", "false"),
}
def head(vals):
  s, p, o, d, sh = vals
  return f'---\ntags: [project]\nstatus: {s}\npriority: {p}\nowner: "{o}"\ndue: {d}\nshipped: {sh}\n---\n'
def apply(get, put):
  put("tags/project.md", TAG)
  for path, vals in NOTES.items():
    old = get(path)
    title = pathlib.Path(path).stem
    body = old if old is not None else f"# {title}\n\nA small project.\n"
    body = re.sub(r"^---\n.*?\n---\n", "", body, flags=re.S)
    put(path, head(vals) + body)
target = sys.argv[1]
if target.endswith(".json"):
  d = json.load(open(target))
  apply(d.get, d.__setitem__)
  json.dump(d, open(target, "w"), ensure_ascii=False, indent=1)
else:
  root = pathlib.Path(target)
  def get(p):
    f = root / p
    return f.read_text() if f.exists() else None
  def put(p, t):
    f = root / p; f.parent.mkdir(parents=True, exist_ok=True); f.write_text(t)
  apply(get, put)

# A canvas board for the Canvases page and the board screen.
import json as _json
CANVAS = {"nodes": [
  {"id": "g1", "type": "group", "x": -40, "y": -60, "width": 760, "height": 420, "label": "Launch"},
  {"id": "t1", "type": "text", "x": 0, "y": 0, "width": 260, "height": 120, "text": "## Goal\nShip Atlas to ten teams before the holidays.", "color": "4"},
  {"id": "f1", "type": "file", "x": 380, "y": 0, "width": 300, "height": 180, "file": "Projects/Project Atlas.md"},
  {"id": "t2", "type": "text", "x": 0, "y": 200, "width": 260, "height": 100, "text": "Open questions\n- Pricing\n- Onboarding", "color": "2"},
  {"id": "l1", "type": "link", "x": 820, "y": 40, "width": 260, "height": 120, "url": "https://getkore.xyz"}],
  "edges": [{"id": "e1", "fromNode": "t1", "fromSide": "right", "toNode": "f1", "toSide": "left", "toEnd": "arrow"},
            {"id": "e2", "fromNode": "t1", "fromSide": "bottom", "toNode": "t2", "toSide": "top", "label": "risks"}]}
if target.endswith(".json"):
  d = json.load(open(target)); d["Boards/Launch.canvas"] = _json.dumps(CANVAS, indent=1); json.dump(d, open(target, "w"), ensure_ascii=False, indent=1)
else:
  f = pathlib.Path(target) / "Boards" / "Launch.canvas"; f.parent.mkdir(parents=True, exist_ok=True); f.write_text(_json.dumps(CANVAS, indent=1))

# A cyber-brain memory for the Memory page: the contract, NOW, a loop, a
# decision and one episode.
MEMORY = {
  "AGENTS.md": "---\ncyber_brain: \"0.4\"\n---\n# Agents\n\nRead System/identity/NOW.md first.\n",
  "System/identity/NOW.md": "# Now\n\nShipping Atlas to ten teams before the holidays. Pricing page is the open question.\n",
  "System/memory/loops.md": "# Loops\n\n## loop-pricing\n- title: Decide Atlas pricing\n- status: waiting-user\n- opened: 2026-12-10\n- resurface: 2026-12-16\n\n## loop-onboarding\n- title: Rewrite the onboarding checklist\n- status: open\n- owner: claude-code\n- opened: 2026-12-11\n",
  "System/memory/decisions/2026-12-10-atlas-first.md": "---\ndescription: Atlas ships before Orbit; Orbit waits for January.\n---\n# Atlas ships first\n",
  "System/memory/episodes/2026-12-13-1030-atlas-plan.md": "---\ntype: episode\nagent: claude-code\nstarted: 2026-12-13T10:30:00+01:00\nended: 2026-12-13T11:05:00+01:00\nduration_min: 35\ntouched:\n  - \"[[Project Atlas]]\"\n  - \"[[Ada Lovelace]]\"\n---\n# Planned the Atlas launch\n\nWent through Project Atlas with Mario, split the launch into three steps and moved the pricing question to a loop.\n\n## Learned\n- Atlas launches to ten teams before the holidays -> [[Project Atlas]]\n- Ada owns onboarding (waiting for dream)\n",
  "System/memory/episodes/2026-12-12-1800-orbit.md": "---\ntype: episode\nagent: codex\nstarted: 2026-12-12T18:00:00+01:00\nduration_min: 12\ntouched:\n  - \"[[Orbit]]\"\n---\n# Moved Orbit to January\n\nUpdated Orbit's due date and noted why.\n",
}
for rel, text in MEMORY.items():
  if target.endswith(".json"):
    d = json.load(open(target)); d[rel] = text; json.dump(d, open(target, "w"), ensure_ascii=False, indent=1)
  else:
    f = pathlib.Path(target) / rel; f.parent.mkdir(parents=True, exist_ok=True); f.write_text(text)
