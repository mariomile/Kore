# CI only: adds a "project" type (fields + two saved views) to the synthetic vault, for the collection shots.
import sys, os, json, pathlib, re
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
  - id: calendar
    name: Calendar
    view: calendar
    start: due
  - id: timeline
    name: Timeline
    view: timeline
    zoom: month
  - id: grid
    name: Grid
    view: grid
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

# A web page and a PDF for the file pages.
def _pdf(lines):
  text = "BT /F1 22 Tf 72 720 Td 28 TL " + " ".join("(%s) '" % l for l in lines) + " ET"
  objs = ["<< /Type /Catalog /Pages 2 0 R >>", "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
          "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>",
          "<< /Length %d >>\nstream\n%s\nendstream" % (len(text), text), "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"]
  out, offs = "%PDF-1.4\n", []
  for i, o in enumerate(objs):
    offs.append(len(out)); out += "%d 0 obj\n%s\nendobj\n" % (i + 1, o)
  x = len(out)
  out += "xref\n0 %d\n0000000000 65535 f \n" % (len(objs) + 1) + "".join("%010d 00000 n \n" % o for o in offs)
  out += "trailer\n<< /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n" % (len(objs) + 1, x)
  return out
import datetime as _dt
_today = _dt.date.today()
_ago = lambda years: _today.replace(year=_today.year - years) if not (_today.month == 2 and _today.day == 29) else _today.replace(year=_today.year - years, day=28)
FILES = {
  # On this day: last year's and three years ago's daily notes.
  "daily/%s.md" % _ago(1).isoformat(): "Shipped the first Atlas prototype to three teams. Ada thinks the sync story is the hook.\n\n- [x] Demo to Ada\n",
  "daily/%s.md" % _ago(3).isoformat(): "First day at the new studio. Set up the vault and [wrote the plan](https://example.com/plan?s=12) for the year.\n",
  "Projects.base": "filters:\n  and:\n    - file.hasTag(\"project\")\nformulas:\n  days_left: (date(due) - today()).days\nviews:\n  - type: table\n    name: Active\n    order:\n      - file.name\n      - status\n      - due\n      - formula.days_left\n  - type: cards\n    name: Gallery\n",
  "Files/Pricing.html": "<!doctype html><html><head><title>Atlas pricing</title><style>body{font:16px -apple-system;margin:40px;color:#17181c}h1{font-size:28px}td{padding:8px 16px;border-bottom:1px solid #eee}</style></head><body><h1>Atlas pricing</h1><table><tr><td>Team</td><td>$8 / seat</td></tr><tr><td>Business</td><td>$14 / seat</td></tr></table><p id=n></p><script>document.getElementById('n').textContent='Scripts run: '+(2+2)</script></body></html>\n",
  # The note-drag flow: a card in Inbox goes to Archive.
  "Inbox/Drag me.md": "# Drag me\n\nOnto a folder.\n",
  "Archive/Old plan.md": "# Old plan\n\nKept for the record.\n",
  # Callouts with paragraphs and a list inside (Mario 2026-12-20).
  "Callout sample.md": "# Callout sample\n\n> [!summary] What's in this module\n> A guide for people starting from zero.\n>\n> **Five things to take home:**\n>\n> - 401 means who are you\n> - 403 means not allowed\n> - Keys never in the browser\n>\n> **Level:** beginners.\n\nAfter the callout.\n\n## Success comes down to caring\n[Sahil Bloom on Twitter / X](https://x.com/SahilBloom/status/1736000000000000000)\n**Author**: Sahil Bloom\n",
  # Room around an X post's card (GapFlowUITests, Mario 2026-12-20).
  "Gaps sample.md": "# Gaps sample\n- [@brian_armstrong](https://x.com/brian_armstrong/status/1) [[X posts]]\n- **Sahil Bloom** [@SahilBloom](https://x.com/SahilBloom) [19 Dec 2025](https://x.com/SahilBloom/status/2) [[X posts]]\n\n  > So much of success comes down to just being someone who cares.",
  "Gaps steps.md": "# Gaps steps\n- [@brian_armstrong](https://x.com/brian_armstrong/status/1) [[X posts]]\n- **Sahil Bloom** [@SahilBloom](https://x.com/SahilBloom) [19 Dec 2025](https://x.com/SahilBloom/status/2) [[X posts]]\n\n  > So much of success comes down to just being someone who cares.",
  # Agent ink for the While you were away flow (-KoreAgentInkSeed): runs a
  # few minutes in the future, so no earlier flow's typing hides them.
  ".ink-seed.json": json.dumps([{"path": "Projects/Garden.md", "agent": "Claude", "why": "Planned the garden", "minutesAgo": -5},
                                {"path": "Projects/Orbit.md", "agent": "Codex", "minutesAgo": -4}]),
  # Undo on that card (AwayCardFlowUITests): Gemini added a line to one note
  # and made another; the flow writes in both before it undoes Gemini.
  "Away edited flow.md": "# Away edited flow\n\nWritten before the agent.\nLeft by the agent.\n",
  "Away made flow.md": "# Away made flow\n\nMade by the agent.\n",
  ".ink-seed-undo.json": json.dumps([{"path": "Away edited flow.md", "agent": "Gemini", "minutesAgo": -3, "added": "Left by the agent."},
                                     {"path": "Away made flow.md", "agent": "Gemini", "minutesAgo": -3}]),
  "Files/Brief.pdf": _pdf(["Atlas launch brief", "Ten teams before the holidays.", "Pricing: decide by Dec 16."]),
}
for rel, text in FILES.items():
  if target.endswith(".json"):
    d = json.load(open(target)); d[rel] = text; json.dump(d, open(target, "w"), ensure_ascii=False, indent=1)
  else:
    f = pathlib.Path(target) / rel; f.parent.mkdir(parents=True, exist_ok=True); f.write_text(text)
# A coding agent's folder for the Library shelf (CI runners only: never a
# real ~/.claude).
if os.environ.get("GITHUB_ACTIONS") == "true":
  skill = pathlib.Path.home() / ".claude/skills/release-notes/SKILL.md"
  skill.parent.mkdir(parents=True, exist_ok=True)
  skill.write_text("---\nname: release-notes\ndescription: Write Kore's release notes from the merged PRs, in English, one line each.\n---\n\n# Release notes\n\nRead the merged PRs since the last tag, then write one line per change:\n\n- Lead with what the person can now do.\n- Leave out refactors and CI.\n- Link each PR.\n")
  (pathlib.Path.home() / ".claude/CLAUDE.md").write_text("# House rules\n\nReply in Italian. Run heavy builds with scripts/heavy.\n")
