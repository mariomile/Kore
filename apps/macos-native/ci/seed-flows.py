"""The notes the end-to-end flows (KoreMacUITests) need, on top of ci/seed-vault.sh:
the test runner can read the vault but not write it.

    python3 ci/seed-flows.py <vault folder>

A new flow adds its notes here, never to the workflow. A flow that needs an
environment variable calls `flow_env(name, value)`: the test reads it as `name`.
"""
import datetime, json, os, pathlib, shutil, sqlite3, struct, subprocess, sys, tempfile, time, zipfile, zlib


def flow_env(name, value):
    with open(os.environ.get("GITHUB_ENV", os.devnull), "a") as env:
        env.write(f"TEST_RUNNER_{name}={value}\n")


root = pathlib.Path(sys.argv[1]).resolve()
flow_env("KORE_UITEST_VAULT", root)
flow_env("KORE_UITEST_CLOUD", "http://127.0.0.1:8791")
flow_env("KORE_FIXTURES", pathlib.Path(__file__).resolve().parents[2] / "ios-native/bench/connector-fixtures")
# An X post as the share sheet saves it, on today's daily (XPostFlowUITests).
w = h = 80
rows = b"".join(b"\x00" + bytes((40, 150, 160) * w) for y in range(h))
chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
(root / "assets").mkdir(exist_ok=True); (root / "assets" / "x-avatar-flow_author.png").write_bytes(png)
daily = root / "daily" / (datetime.date.today().isoformat() + ".md"); daily.parent.mkdir(exist_ok=True)
text = daily.read_text() if daily.exists() else "# Today\n"
daily.write_text(text.rstrip("\n") + "\n\n## Links\n- ![|40](assets/x-avatar-flow_author.png) **Flow Author** [@flow_author](https://x.com/flow_author) [17 Dec 2026](https://x.com/flow_author/status/2001234567890123456) [[X posts]]\n  > We are in the hottest B2B ad sales market I've ever seen.\n  >\n  > If you're a B2B creator, now is the time to get rich.\n")
# A note whose file name is a moment and a slug, as agents write them (ChatFlowUITests).
(root / "Inbox").mkdir(exist_ok=True)
(root / "Inbox" / "2026-12-21-0930-one-oven-for-two-shops.md").write_text("# A shared oven\nThe trial runs in two shops.\n")
# Two saved posts in a row as closed blocks (PostBlockFlowUITests), the second with a picture.
(root / "assets" / "post-picture.png").write_bytes(png)
(root / "Posts sample.md").write_text("# Posts sample\nWords above.\n\n- ![|40](assets/x-avatar-flow_author.png) **Flow One** [@flow_one](https://x.com/flow_one) [17 Dec 2026](https://x.com/flow_one/status/2001234567890123401) [[X posts]]\n\n  > The first post says its piece.\n- **Flow Two** [@flow_two](https://x.com/flow_two) [18 Dec 2026](https://x.com/flow_two/status/2001234567890123402) [[X posts]]\n\n  > The second post answers it.\n  >\n  > ![](assets/post-picture.png)\n\nWords below.\n")
# The UX audit's flows (AuditFlowUITests): a saved X post for the
# palette's preview, and this week's note with nothing in it.
post = '![](https://x.com/kore/status/1868000000000000001)<!-- {"snapshot":{"kind":"x-post","data":{"id":"1868000000000000001","createdAt":"2026-12-17T09:30:00.000Z","author":{"name":"Audit Author","handle":"audit"},"body":[{"type":"text","text":"Auditflow words of the post."}]}}} -->'
(root / "Audit post.md").write_text("# Audit post\n\n" + post + "\n\nAfter the post.\n")
year, week, _ = datetime.date.today().isocalendar()
(root / "weekly").mkdir(exist_ok=True); (root / "weekly" / f"{year}-W{week:02d}.md").write_text("- \n")
# Note embeds in place (NoteEmbedFlowUITests): a note embedded on its own line, between two paragraphs.
(root / "Knowledge").mkdir(exist_ok=True)
(root / "Knowledge" / "Note embed flow.md").write_text("# Note embed flow\n\nWho runs design:\n\n![[Embedded flow card]]\n\nNext steps by Friday.\n")
(root / "Knowledge" / "Embedded flow card.md").write_text("# Embedded flow card\n\nLeads design on the launch. Likes short meetings.\n")
(root / "Knowledge" / "Note embed twice.md").write_text("# Note embed twice\n\n![[Embedded flow card]]\n\nBetween the two.\n\n![[Embedded flow card]]\n\nEnd.\n")
# Task states, comments, footnotes (NoteMarksFlowUITests).
(root / "Knowledge" / "Marks flow.md").write_text("# Marks flow\n\n- [ ] Write the landing\n- [/] Copy reviewed by Giulia\n- [-] Launch on Product Hunt\n- [>] Video demo\n\nThe launch moves to Friday[^1] because pricing is open. %%ask about the budget%%\n\n[^1]: Decided on the call of the 18th.\n")
# Marks inside marks, a callout's title and a divider (NoteMarksFlowUITests).
(root / "Knowledge" / "Trip flow.md").write_text("# Trip flow\n\n> [!tip] Booked [[2031-03-04]] with [[Ada Moss|Ada]]\n> Trains on [[2031-03-05]], see [the guide](https://example.com/guide).\n\n*\"Pack **light** and leave early\"*\n\nSome **bold with *both* inside** it.\n\n---\n\nAfter the line.\n")
# Diagrams (DiagramFlowUITests): a flowchart, a chart and a formula, drawn with Pele and KaTeX.
(root / "Diagram flow.md").write_text("# Diagram flow\n\nThe plan.\n\n```mermaid\nflowchart LR\n  F[\"Basics\"] --> B1[\"Block 1: read APIs\"]\n  B1 --> B2[\"Block 2: build\"]\n  B2 --> C[\"Cheatsheet\"]\n  classDef base fill:#e8f3ff,stroke:#2563eb,color:#0f172a;\n  class F base;\n```\n\nWhere the time goes.\n\n```mermaid\npie title Week\n  \"Build\" : 45\n  \"Review\" : 30\n  \"Meetings\" : 25\n```\n\n```math\nE = mc^2\n```\n\nThe end.\n")
# Nested tags for the sidebar's tag tree (SidebarFlowUITests).
(root / "Tag tree flow.md").write_text("---\ntags: [domain/product/framework]\n---\n# Tag tree flow\n")
(root / "Tag tree flow two.md").write_text("# Tag tree flow two\n\n#domain/growth\n")
# Replace in vault (ReplaceFlowUITests): two prose matches, one in code, one in a link address.
(root / "Replace flow.md").write_text("# Replace flow\n\nA zebracornflow here and zebracornflow there.\n\n`zebracornflow` in code, [a link](https://x.test/zebracornflow).\n")
# A note with a backlink to click before a search (SearchFlowUITests).
(root / "Keysflow harbor.md").write_text("# Keysflow harbor\n\nA short note.\n")
(root / "Keysflow source.md").write_text("# Keysflow source\n\nSee [[Keysflow harbor]].\n")
# Notes typed in as they open (PageArrivalFlowUITests).
(root / "Arrivalflow note.md").write_text("# Arrivalflow note\n\nThe body stays as it was.\n")
(root / "Arrivalflow return.md").write_text("# Arrivalflow return\n\nLeft here.")
# Embedded collection (EmbedFlowUITests): the fence at the note's top, in view.
(root / "Embed flow.md").write_text("# Embed flow\n\n```collection\ntag: project\n```\n\nAfter the view.\n")
# A type's saved view in a note, and a block of a view its type lost.
(root / "Saved view embed.md").write_text("# Saved view embed\n\n```collection\ntag: flowtrip\nsaved: stages\n```\n\nAfter the view.\n\n```collection\ntag: flowtrip\nsaved: lost\n```\n\nThe end.\n")
(root / "tags" / "flowtrip.md").write_text("---\nkore: tag\nproperties:\n  - key: stage\n    name: Stage\n    type: select\n    options: [Packed, Away]\nviews:\n  - id: every\n    name: Every trip\n    view: table\n  - id: stages\n    name: By stage\n    view: board\n    group: stage\n---\n")
(root / "Fjordflow.md").write_text("---\ntags: [flowtrip]\nstage: Packed\n---\n# Fjordflow\n")
(root / "Duneflow.md").write_text("---\ntags: [flowtrip]\nstage: Away\n---\n# Duneflow\n")
# A type's views (TypeViewsFlowUITests): the type, its notes, a note per flow, and a block whose type is gone.
(root / "tags" / "flowplan.md").write_text("---\nkore: tag\nproperties:\n  - key: stage\n    name: Stage\n    type: select\n    options: [Next, Done]\nviews:\n  - id: every\n    name: Every plan\n    view: table\n  - id: board\n    name: By stage\n    view: board\n    group: stage\n---\n")
for title, stage in (("Boathouse roof", "Next"), ("Lamp oil", "Next"), ("Harbour map", "Done")):
    (root / f"{title}.md").write_text(f"---\ntags: [flowplan]\nstage: {stage}\n---\n# {title}\n")
for title in ("Views slash flow", "Views new flow", "Views target flow"):
    (root / f"{title}.md").write_text(f"# {title}\n\nBefore the view.\n")
(root / "Views gone flow.md").write_text("# Views gone flow\n\n```collection\ntag: goneflow\n```\n\nThe end.\n")
(root / "Goneflow note.md").write_text("---\ntags: [goneflow]\n---\n# Goneflow note\n")
# An HTML fence 60 tall that a click opens to 1,560 (WebEmbedFlowUITests).
(root / "HTML height flow.md").write_text("# HTML height flow\n\n```embed\n<style>*{margin:0}summary{height:60px;line-height:60px}li{height:50px}ul{padding:0 16px}</style><details><summary>Next days</summary><ul>" + "".join(f"<li>Day {day}</li>" for day in range(1, 31)) + "</ul></details>\n```\n\n" + "".join(f"Line {line} under the widget.\n\n" for line in range(1, 41)))
# An HTML fence that gets shorter by itself, above another one (WebEmbedFlowUITests).
(root / "HTML place flow.md").write_text("# HTML place flow\n\n```embed\n<div id=\"box\" style=\"height:300px\">Shorter soon</div><script>setTimeout(() => box.style.height = '100px', 20000)</script>\n```\n\n" + "".join(f"Line {line} between the widgets.\n\n" for line in range(1, 13)) + "```embed\n<p>Another widget</p>\n```\n\n" + "".join(f"Line {line} under both.\n\n" for line in range(1, 41)))
# A reusable collection (EmbedFlowUITests): its own note picks two of the three books.
(root / "tags" / "flowbook.md").write_text("---\nkore: tag\nproperties:\n  - key: shelf\n    name: Shelf\n    type: relation\n---\n# flowbook\n")
for title, head in (("Flow shelf north", ""), ("Atlasflow", "---\ntags: [flowbook]\nshelf: \"[[Flow shelf north]]\"\n---\n"),
                    ("Ferryflow", "---\ntags: [flowbook]\nshelf: \"[[Flow shelf north]]\"\n---\n"), ("Tidesflow", "---\ntags: [flowbook]\n---\n")):
    (root / f"{title}.md").write_text(head + f"# {title}\n")
(root / "Readingflow view.md").write_text("---\nkoreCollection: true\nkore:\n  collection:\n    version: 1\n    sources:\n      tags: [flowbook]\n      relation:\n        key: shelf\n        target: \"[[Flow shelf north]]\"\n      include: []\n      exclude: []\n---\n# Readingflow view\n")
(root / "Reusable embed.md").write_text("# Reusable embed\n\n```collection\ncollection: Readingflow view\n```\n\nAfter the view.\n")
# Embed fences (WebEmbedFlowUITests): a link card, an HTML row behind Show, a private note's lock.
(root / "Web embed flow.md").write_text("# Web embed flow\n\nA link:\n\n```embed\nhttps://example.com\n```\n\nSome markup:\n\n```embed\n<div style=\"padding:16px\"><h3>Hello widget</h3><p>Raw HTML in a frame.</p></div>\n```\n\nThe end.\n")
(root / "Iframe flow.md").write_text("# Iframe flow\n\nThe harbour, from its site:\n\n<iframe src=\"https://example.com/\" title=\"Harbour map\" width=\"600\" height=\"320\"></iframe>\n\nNot over https, so it stays as typed:\n\n<iframe src=\"http://example.com/\"></iframe>\n\nThe end.\n")
(root / "Private embed flow.md").write_text("---\nprivate: true\n---\n# Private embed flow\n\n```embed\n<div>secret widget</div>\n```\n\nThe end.\n")
# A type whose notes hold fields it does not declare (FieldsOutsideTypeFlowUITests):
# an open note per theme, and three more that give `status` its few values.
fields = [("email", "Email", "email"), ("company", "Company", "text"), ("birthday", "Birthday", "date"), ("phone", "Phone", "phone")]
(root / "tags" / "crew.md").write_text("---\nkore: tag\nproperties:\n" + "".join(
    f"  - key: {key}\n    name: {name}\n    type: {kind}\n" for key, name, kind in fields) + "---\n# crew\n")
for name in ("light", "dark"):
    (root / f"Crew flow {name}.md").write_text(
        "---\ntags: [crew]\ncompany: Tide Works\ndescription: Met at the harbour fair, keeps the winches running\n"
        f"status: backlog\ncategory: other\n---\n# Crew flow {name}\n\nAsk about the north quay.\n")
for name, status in (("Ama Reef", "active"), ("Bo Keel", "backlog"), ("Cleo Mast", "active")):
    (root / f"{name}.md").write_text(f"---\ntags: [crew]\nstatus: {status}\n---\n# {name}\n")
# Folder pages (FolderFlowUITests): a subfolder holding a note and a folder with one more.
for rel in ("Folder flow/Top.md", "Folder flow/Inner/Alpha.md", "Folder flow/Inner/Deep/Beta.md"):
    (root / rel).parent.mkdir(parents=True, exist_ok=True); (root / rel).write_text("# " + pathlib.Path(rel).stem + "\n")
# Pictures, a named link and two sections (PictureFlowUITests).
(root / "attachments").mkdir(exist_ok=True)
for name, (pw, ph, tone) in {"flow-a.png": (640, 240, (90, 120, 200)), "flow-b.png": (480, 300, (200, 140, 90))}.items():
    body = b"".join(b"\x00" + bytes(tone * pw) for y in range(ph))
    (root / "attachments" / name).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", pw, ph, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(body)) + chunk(b"IEND", b""))
(root / "Pictures flow.md").write_text("# Pictures flow\n\n## [[First section]]\n\nSee [Linear](https://linear.app) for the look.\n\n![[flow-a.png]]![[flow-b.png]]\n\n## Second section\n\nThe end.\n")
# Bases (BasesFlowUITests): one base over the project notes.
(root / "Project base.base").write_text("filters:\n  and:\n    - file.hasTag(\"project\")\nviews:\n  - type: table\n    name: Every project\n")
# Memory (MemoryFlowUITests): seed-types.py writes the contract; add its USER.md.
(root / "System" / "identity").mkdir(parents=True, exist_ok=True)
(root / "System" / "identity" / "USER.md").write_text("# USER\n\nWho the user is.\n")
# Episode undo (MemoryUndoFlowUITests): the kit's own scripts, which Undo runs with Node.
shutil.copytree(pathlib.Path(__file__).resolve().parents[3] / "crates/kit-script/kit/scripts", root / "System" / "scripts", dirs_exist_ok=True)
# The memory script allowed, checked and updated (MemoryKitFlowUITests): a vault of
# its own on an older kit, which nobody allowed on this Mac yet.
kit_vault = root.parent / "flow-memory"
shutil.copytree(root / "System", kit_vault / "System", dirs_exist_ok=True)
shutil.copy(root / "AGENTS.md", kit_vault / "AGENTS.md")
with open(kit_vault / "AGENTS.md", "a") as contract:
    contract.write("\nKitflow keeps this line.\n")
flow_env("KORE_UITEST_MEMORY_VAULT", kit_vault)
# Properties panel + drawn title (NoteFieldsFlowUITests): no `# ` line, three fields, one empty.
(root / "Fields flow.md").write_text("---\nowner: Mario\nlanguage: it\nrelated:\n---\nBody of the fields flow.\n")
(root / "Title flow.md").write_text("---\nowner: Mario\n---\nBody of the title flow.\n")
# An episode as the memory writes it (NoteFieldsFlowUITests): a long `runs:` list
# once pushed every other field off the page (Mario 2026-12-21).
runs = "".join(f"  - \"2026-12-21T04:09:{10 + i:02d}Z claude set_properties #{i % 3 + 1}\"\n" for i in range(12))
(root / "Episode flow.md").write_text("---\ntype: episode\nagent: claude\ndate: 2026-12-21\nduration_min: 1\nby: user\nruns:\n" + runs + "---\n# Episode flow\n\nEpisode flow body.\n")
# A title, its properties and nothing written yet, linked from two notes (NoteFieldsFlowUITests).
# One per theme: the flow types in it, and the next launch opens what it left.
for theme in ("light", "dark"):
    (root / f"Harbour plan {theme}.md").write_text(f"---\nstatus: active\nowner: Lina\narea: Harbour\ndue: 2031-03-04\n---\n# Harbour plan {theme}\n")
for title in ("Tide table", "Crane rota"):
    (root / f"{title}.md").write_text(f"# {title}\n\nGoes with [[Harbour plan light]] and [[Harbour plan dark]].\n")
# Eight properties, four of them empty, over one empty bullet and two backlinks, in a
# note named by a word no dictionary has (NoteFieldsFlowUITests). One per theme.
for theme in ("light", "dark"):
    (root / f"Harbur log {theme}.md").write_text(
        "---\ntags: [quay]\ndescription: Berths and who holds them\nstatus: backlog\ncategory: other\n"
        f"email:\nphone:\ncompany:\nmet:\n---\n# Harbur log {theme}\n- ")
    for title in ("Buoy list", "Winch list"):
        (root / f"{title} {theme}.md").write_text(f"# {title} {theme}\n\nKept with [[Harbur log {theme}]].\n")
# Two notes to go back and forth between, and a long one to stop halfway down (NotePlaceFlowUITests).
(root / "Placeflow title.md").write_text("---\nstatus: active\nowner: Lina\n---\n# Placeflow title\n\nWords under a title line.\n")
(root / "Placeflow plain.md").write_text("---\nstatus: active\nowner: Bruno\n---\nWords under a drawn name.\n")
(root / "Placeflow long.md").write_text("---\nstatus: active\nowner: Lina\n---\n# Placeflow long\n\n" + "\n\n".join(
    f"Tide line {i} of the harbour log" + ", tide after tide past the old sea wall" * (i % 7) + "." for i in range(1, 161)) + "\n")
# Items that grow from a few words to half a page, so the height of what is out of sight is guessed wrong.
(root / "Placeflow growing.md").write_text("---\nstatus: active\nowner: Lina\n---\n# Placeflow growing\n\n" + "\n\n".join(
    f"## Watch {watch}\n\n" + "\n".join(f"- Swell {watch}.{item}" + ", tide after tide past the old sea wall" * (watch * item % 19) + "." for item in range(1, 9))
    for watch in range(1, 25)) + "\n")
# Options wider than their picker (PickerFlowUITests, Mario 2026-12-22).
(root / "Long option flow.md").write_text("---\nruns:\n  - short\n  - \"2026-12-21T04:09:14Z claude set_properties on every note of the projects folder #1\"\n  - \"2026-12-21T04:09:14Z claude set_properties on every note of the projects folder #2\"\n---\n# Long option flow\n\nLong option body.\n")
# Block drag (BlockFlowUITests): a note to drop a block into, and one to drag it from.
(root / "Dragflow Target.md").write_text("# Dragflow Target\n\nLanding spot.\n")
(root / "Dragflow Source.md").write_text("# Dragflow Source\n\n- Dragflow block ^dragf1\n\nSee [[#^dragf1]] and [[#^stays1]].\n\nStays here ^stays1\n")
# One Undo per note (EditorHistoryFlowUITests): two notes side by side, one with a task
# (done, so it takes no place in the Tasks page's open ones).
(root / "Historyflow One.md").write_text("# Historyflow One\n\nHarbour line.\n\n- [x] Historyflow task\n")
# Where Undo leaves the caret (UndoCaretFlowUITests), one note for each edit;
# and what is written over a selected block ("over").
(root / "Seawall return.md").write_text("# Seawall return\n\nHarbour.\n")
(root / "Seawall title.md").write_text("# Seawall title\n\nHarbour.\n")
(root / "Seawall items.md").write_text("# Seawall items\n\n- one\n- two")
(root / "Seawall over.md").write_text("# Seawall over\n\n- one\n- two\n- three")
(root / "Seawall box.md").write_text("# Seawall box\n\n- [ ] Seawall task\n\nHarbour.")
(root / "Historyflow Two.md").write_text("# Historyflow Two\n\nOrchard line.\n")
# Undo of words typed under a task (GapFlowUITests): the task is the note's last line, and done.
(root / "Undoflow.md").write_text("# Undoflow\n\nQuay line.\n\n- [x] Undoflow task\n")
# Turn into a callout and back (BlockFlowUITests): an item with a child, from the block's menu.
(root / "Callout flow.md").write_text("# Callout flow\n\nBefore it.\n\n- Calloutflow plan\n\t- Calloutflow child\n\nAfter it.\n")
# A numbered list inside a bullet (NestedNumbersFlowUITests): one to type, one whose
# numbers are only words, as in an answer copied from elsewhere.
(root / "Numbers flow.md").write_text("# Numbers flow\n\n- Numbersflow plan")
answer = "\n\n".join(f"    {words}" for words in ["Boots and a coat.", "**2. Tickets**", "Two for the train.", "**3. Keys**", "Under the pot."])
(root / "Answer flow.md").write_text(f"# Answer flow\n\n- Answerflow plan\n  - **1. Pack**\n\n{answer}\n- After it\n")
# Titles, words and quotes to take under the bullet above them (NestedTitlesFlowUITests).
parts = ["- Titlesflow plan", "## Before you leave", "Two bags and a map.", "### 1. Boots", "> Waxed the night before.", "### 2. Tickets", "> Two for the train."]
(root / "Titles flow.md").write_text("# Titles flow\n\n" + "\n\n".join(parts) + "\n")
# Callouts with a fold sign (BlockFlowUITests): one starts shut, one open with a title of two lines.
(root / "Callout fold flow.md").write_text("# Callout fold flow\n\n> [!note]- Foldflow packing\n> - Tickets\n> - Charger\n\n> [!tip]+ Foldflow plan for the three days in the mountains, with the huts, the trains and the two evenings in town\n> Leave before eight.\n\nAfter them.\n")
# Signature interactions (SignatureFlowUITests): lines of links to peek, the note
# they name, and two notes to swipe between.
(root / "Peek target.md").write_text("# Peek target\n\nThe peeked note.\n")
links = "\n\n".join(" ".join(["[[Peek target]]"] * 12) for _ in range(14))
(root / "Peek flow.md").write_text("# Peek flow\n\n" + links + "\n")
# One link as long as its row, with room under it (LinkPeekFlowUITests).
(root / "Hover target.md").write_text("# Hover target\n\nThe hovered note.\n")
(root / "Hover flow.md").write_text("# Hover flow\n\n[[Hover target|A link as long as the row it stands in, so that the pointer finds it at once, and then some]]\n\nHoverflow words.\n")
(root / "Swipe flow alpha.md").write_text("# Swipe flow alpha\n\nSwipeflow alpha body.\n")
(root / "Swipe flow beta.md").write_text("# Swipe flow beta\n\nSwipeflow beta body.\n")
# Missing Tauri flows (MissingFlowsUITests): a note named in another's prose,
# and a project folder note with a section to move a task into.
(root / "Lighthouseflow.md").write_text("# Lighthouseflow\n\nThe lighthouse note.\n")
(root / "Harbor flow.md").write_text("# Harbor flow\n\nWe passed the lighthouseflow at dawn.\n")
(root / "Moveflow").mkdir(exist_ok=True)
(root / "Moveflow" / "Moveflow.md").write_text("# Moveflow\n\n## Next\n\n- [ ] Already planned ^mv0001\n\n## Later\n\nSomeday.\n")
(root / "Moveflow errands.md").write_text("# Moveflow errands\n\n- [ ] Pack the moveflowbox ^mv0002\n")
(root / "Keyflow errands.md").write_text("# Keyflow errands\n\n- [ ] Fold the keyflowmap ^kf0001\n- [ ] Charge the keyflowlamp ^kf0002\n- [ ] Water the keyflowplant ^kf0003\n")
(root / "Linkflow errands.md").write_text("# Linkflow errands\n\nTagged #linkflowtag.\n\n- [ ] Read the linkflowchart ^lf0001\n- [ ] File the linkflowmemo ^lf0002\n")
(root / "Dialogflow errands.md").write_text("# Dialogflow errands\n\n- [ ] Pack the dialogflowbox ^df0001\n")
# Tauri's commands (TauriCommandsFlowUITests): two notes side by side, and a private one.
(root / "Pane flow left.md").write_text("# Pane flow left\n\nLeft body.\n")
(root / "Pane flow right.md").write_text("# Pane flow right\n\nRight body.\n")
(root / "Summary flow open.md").write_text("# Summary flow open\n\nRead this one.\n")
(root / "Heading flow.md").write_text("# Heading flow\n\nHeading body.\n")
(root / "Private summary flow.md").write_text("---\nprivate: true\n---\n# Private summary flow\n\nKept here.\n")
# Move to Trash and moved notes (TrashFlowUITests, MovedPagesFlowUITests), high enough in the sidebar to click: a note that is only a title, as a quick capture leaves it, and two more.
(root / "Bin flow").mkdir(exist_ok=True)
(root / "Bin flow" / "- Trashflow harbor.md").write_text("# - Trashflow harbor\n")
for name in ("Trashflow lantern", "Trashflow kept", "Movedflow ferry", "Movedflow anchor"):
    (root / "Bin flow" / f"{name}.md").write_text(f"# {name}\n\nA line under it.\n")
(root / "Movedflow guide.md").write_text("# Movedflow guide\n\n[[Movedflow ferry]] and [[Bin flow/Movedflow ferry|the boat]]\n")
# Settings brought over from Kore (TauriImportFlowUITests): the Kore app's
# settings.json with one type-event automation behind a gate script.
here = root.parent
(here / "tauri-settings.json").write_text(json.dumps({
    "agentRoutines": [{"id": "8a1c4a5e-6f0b-4d55-9a1e-2f7f6d2b9c01", "graphRoot": str(root),
        "name": "File new projects", "agentSlug": None, "prompt": "Give every new project a status.",
        "script": "git log -1 --oneline", "schedule": {"kind": "event", "event": "row-created", "tag": "project"},
        "enabled": True, "lastRunMs": None, "runs": [], "consecutiveFailures": 0, "retryAtMs": None, "retryContext": None}],
    "aiPrompts": [{"id": "tauri-prompt-1", "label": "Make it shorter", "body": "Shorten: {{selectedText}}", "mode": "replace"}],
}))
flow_env("KORE_UITEST_TAURI_SETTINGS", here / "tauri-settings.json")
# A Kore app (Tauri) backup (BackupRestoreFlowUITests): a note, the index
# snapshot with one saved chat, and one automation, as backup.rs writes it.
(here / "restore-here").mkdir(exist_ok=True)
db = pathlib.Path(tempfile.mkdtemp()) / "index.sqlite"
con = sqlite3.connect(db)
con.executescript("""
CREATE TABLE chat_conversations (id TEXT PRIMARY KEY NOT NULL, title TEXT NOT NULL, created_ms INTEGER NOT NULL, updated_ms INTEGER NOT NULL);
CREATE TABLE chat_messages (id TEXT PRIMARY KEY NOT NULL, conversation_id TEXT NOT NULL, seq INTEGER NOT NULL, user_text TEXT NOT NULL,
  attachments TEXT NOT NULL, parts TEXT NOT NULL, response_messages TEXT NOT NULL, created_ms INTEGER NOT NULL);
INSERT INTO chat_conversations VALUES ('6f1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d', 'Budget from the Kore app', 1765000000000, 1765000100000);
INSERT INTO chat_messages VALUES ('7a1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d', '6f1b2c3d-4e5f-4a6b-8c7d-9e0f1a2b3c4d', 0, 'What did we spend on the offsite?', '[]',
  '[{"kind":"tool","call":{"tool":"search","toolCallId":"t1","query":"offsite budget"},"result":null,"error":null},{"kind":"text","text":"About 1,200 euros, mostly travel."}]', '[]', 1765000000000);
"""); con.commit(); con.close()
automation = {"id": "9b1c4a5e-6f0b-4d55-9a1e-2f7f6d2b9c02", "graphRoot": "/Users/someone/marioverse", "name": "Morning plan",
              "agentSlug": None, "prompt": "Plan my day from the daily note.", "schedule": {"kind": "daily", "time": "08:30"},
              "enabled": True, "lastRunMs": None, "runs": [], "consecutiveFailures": 0, "retryAtMs": None, "retryContext": None}
with zipfile.ZipFile(here / "marioverse-2026-12-21.zip", "w", zipfile.ZIP_DEFLATED) as z:
    z.writestr(".kore/backup.json", json.dumps({"version": 1, "automations": [automation]}))
    z.write(db, ".kore/index.sqlite")
    z.writestr("notes/", "")
    z.writestr("notes/Restored from the Kore app.md", "# Restored from the Kore app\n\nThis note came back from a Kore app backup.\n")
flow_env("KORE_UITEST_TAURI_BACKUP", here / "marioverse-2026-12-21.zip")
flow_env("KORE_UITEST_RESTORE_INTO", here / "restore-here")
# Pinned notes in the vault's own order (SidebarArrangeFlowUITests), beside the bare-pinned Recipes.
(root / "Knowledge" / "Pin flow alpha.md").write_text("---\npinned: 1\n---\n# Pin flow alpha\n")
(root / "Knowledge" / "Pin flow beta.md").write_text("---\npinned: 0\n---\n# Pin flow beta\n")
# A pinned day, after the numbered notes and before Recipes (a day's title sorts as its date).
(root / "daily" / "2026-02-03.md").write_text("---\npinned: true\n---\nThe day we chose Lisbon.\n")
# Pages inside a note (PageFlowUITests): one page with lines in it, a note to make pages in, a note to move a line to.
(root / "Page flow.md").write_text("# Page flow\n\nThe plan for the spring.\n\n- Trip plan ^page-tr1p01\n  - Book the flights\n  - [ ] Renew the insurance\n  - [x] Pick the dates\n  - Lisbon first, then Porto by train\n  - Pack light\n  - Call the hotel\n- Shopping list\n  - Sunscreen\n\nEverything else can wait.\n")
(root / "Page guard flow.md").write_text("# Page guard flow\n\n- Guard page ^page-gu4rd1\n  - First thing\n  - Hidden marmalade\n\nAfter the card.\n")
(root / "Page find flow.md").write_text("# Page find flow\n\nStart here.\n\n- Found page ^page-f0und1\n  - Hidden tangerine\n\n" + "".join(f"Paragraph {n} is about lemons, which are not what the flow looks for.\n\n" for n in range(1, 101)) + "A tangerine in sight.\n\n- Second page ^page-f0und2\n  - Another tangerine\n\nAfter.\n")
(root / "Page key flow.md").write_text("# Page key flow\n\nStart here.\n")
(root / "Page make flow.md").write_text("# Page make flow\n\nStart here.\n")
(root / "Page gather flow.md").write_text("# Page gather flow\n\nStart here.\n\n## Gather plan\n\n- Gather hotel\n  - Two nights\n\nGather last")
for theme in ("light", "dark"):
    (root / f"Page place flow {theme}.md").write_text(f"# Page place flow {theme}\n\nStart here.\n\n- Place bullet\n- Place plan ^page-pl4ce1\n  - Book the flights\n  - [ ] Renew the insurance\n  - Lisbon first, then Porto\n\nAfter the page.")
(root / "Page handle flow.md").write_text("# Page handle flow\n\nHandle first\n\nHandle second\n\nHandle third")
(root / "Page move target.md").write_text("# Page move target\n\nLanding here.\n")
# The caret on a line with a mark and no words (CaretFlowUITests).
for theme in ("light", "dark"):
    (root / f"Caret flow {theme}.md").write_text(f"# Caret flow {theme}\n\nHigh tide at nine.\n")
# Left and right from an item's first word (ArrowFlowUITests): the note starts with one, as a day's does.
for theme in ("light", "dark"):
    (root / f"Arrow flow {theme}.md").write_text("- Dune and reef\n- [x] Sail to the cape\n- Quay at noon\n")
    (root / f"Shift flow {theme}.md").write_text("- [x] Dune and reef\n- Quay at noon\n")
    (root / f"Mark flow {theme}.md").write_text("- **Dawn** watch\n- [[Recipes]] first\n- Quay at noon\n")
(root / "Link walk.md").write_text("High water\n\n## [[Recipes]] by the pier\n\nLow tide at noon\n")
# Media that plays in the note (MediaFlowUITests): files both ways a line names one, and a YouTube video with moments.
for name in ("clip.mp4", "clip.webm", "memo.m4a"):
    (root / "attachments").mkdir(exist_ok=True); shutil.copy(pathlib.Path(__file__).parent / "media" / name, root / "attachments" / ("flow-" + name))
(root / "Media flow.md").write_text("# Media flow\n\nThe call, recorded:\n\n![Studio call](attachments/flow-memo.m4a)\n\n- [ ] ![[flow-memo.m4a|Call to transcribe]]\n\nThe demo:\n\n![[flow-clip.mp4]]\n\nThe same in WebM:\n\n![[flow-clip.webm]]\n\nThe end.\n")
video = '![](https://www.youtube.com/watch?v=aircAruvnKk)<!-- {"snapshot":{"kind":"youtube-video","data":{"title":"Flow video","author_name":"Flow channel"}}} -->'
# Tasks that hold a post, a video and a pasted picture (TaskEmbedFlowUITests).
embedded = post.replace("Audit Author", "Ada Lovelace").replace("Auditflow words of the post.", "An embedflow bar that follows the note you are in, and says who is writing.")
(root / "Embedflow home.md").write_text("# Embedflow home\n\nWhere the bar lives.\n")
(root / "Embedflow tasks.md").write_text("# Embedflow tasks\n\n- [ ] Build an embedflow bar for [[Embedflow home]] like " + embedded + " ^em0001\n- [ ] Watch the embedflow talk " + video + " ^em0002\n- [ ] Drop the embedflow column ![[Pasted image 20260712181836.png]], then give the buttons room. ^em0003\n- [ ] " + embedded + " ^em0004\n")
moment = "- [%s](https://youtu.be/aircAruvnKk?t=%d) %s\n"
(root / "Video flow.md").write_text("# Video flow\n\n" + video + "\n\n" + moment % ("1:30", 90, "What a neuron is") + moment % ("5:12", 312, "Weights and biases") + "\n" + "\n\n".join(f"Notes on the talk, paragraph {n}." for n in range(1, 60)) + "\n")
# One of every kind of file, and notes with something to show (FileCardFlowUITests).
sys.path.insert(0, str(pathlib.Path(__file__).resolve().parents[2] / "ios-native/ci"))
import card_files
card_files.write(root / "Card flow")
# A table wider than the page (NoteTableFlowUITests). Its link goes to a note no
# flow opens: a backlink more at the foot moves what a flow clicks there.
long = "for a job that takes a whole sentence to explain, much longer than its column is wide, so its words have to wrap onto more lines than one"
(root / "Wide table.md").write_text("# Wide table\n\n| Tool | Use it when |\n|---|---|\n| rake | " + long + " |\n| [[Movedflow guide\\|can]] | the tomatoes by the wall look **tired**, " + long + " |\n| #garden/hoe | `weeds` |\n\nUnder the table.\n")
# PDFs shown in a note (MediaFlowUITests): one that is locked, one that draws, a wide one in a task.
(root / "PDF flow.md").write_text("# PDF flow\n\n![[Card flow/Locked contract.pdf]]\n\n![Spring works](<Card flow/Harbor report.pdf>)\n\n- [ ] ![[Card flow/Launch slides.pdf]]\n\nThe end.\n")
# Links to a PDF kept in another folder and to one that is nowhere (PDFLinkFlowUITests).
(root / "Trail box").mkdir(exist_ok=True)
shutil.copy(root / "Card flow" / "Harbor report.pdf", root / "Trail box" / "Trail guide #2 (final).pdf")
(root / "PDF links flow.md").write_text("# PDF links flow\n\nBefore the links.\n\n[Walking guide](Trail guide #2 (final).pdf)\n\n[Nowhere](Lost map.pdf)\n\nAfter them.\n")
# Files opened from Finder (OutsidePageFlowUITests): beside the vault, never in it.
outside = root.parent / "outside-files"
shutil.rmtree(outside, ignore_errors=True)
outside.mkdir()
card_files.page(outside / "lake-loop.pdf", 595, 842, f"BT /F2 34 Tf 60 740 Td (Lake loop) Tj ET BT /F1 16 Tf 60 706 Td (Nine kilometres, three hours) Tj ET 0.16 0.45 0.38 rg 60 560 475 110 re f 0 g BT /F1 18 Tf 26 TL 60 510 Td {card_files.PROSE} ET")
card_files.picture(outside / "map.png", 480, 300, lambda x, y: (120, 180, 200) if (x - .5) ** 2 * 2.6 + (y - .5) ** 2 < .05 else (214, 226, 200))
(outside / "trail.html").write_text("<!doctype html><meta charset=utf-8><style>body{margin:56px;font:20px/1.5 system-ui;background:#fff;color:#17181c}h1{font-size:44px;margin:0 0 12px}</style><h1>The lake loop</h1><p>Start from the north car park and keep the water on your left.</p>")
(outside / "route-notes.md").write_text("# Route notes\n\nStart early, the north car park is full by nine.\n\n![Map](map.png)\n\n- [x] Print the map\n- [ ] Check the weather\n\nThe way back is on the east side.\n")
(outside / "loop-notes.md").write_text("# Loop notes\n\n![[lake-loop.pdf]]\n\nThe end.\n")
(outside / "board.canvas").write_text(json.dumps({"nodes": [
    {"id": "a", "type": "text", "text": "North car park", "x": 0, "y": 0, "width": 240, "height": 120, "color": "4"},
    {"id": "b", "type": "file", "file": "route-notes.md", "x": 340, "y": 0, "width": 260, "height": 200}], "edges": [{"id": "e", "fromNode": "a", "toNode": "b"}]}))
(outside / "locked.md").write_text("# Rules of the park\n\nDogs on a lead, no fires.\n")
(outside / "locked.md").chmod(0o444)
flow_env("KORE_UITEST_OUTSIDE", outside)
# The last gaps with Tauri (LastGapsFlowUITests): a tag to click, links to give a look, a task to
# drop on a day, and a file in the folder the project type keeps its notes in.
(daily.parent / f"{datetime.date.today() + datetime.timedelta(days=1)}.md").write_text("#tagturn Lunch with Sam\n\nAfter lunch.\n")
(root / "Tag click flow.md").write_text("# Tag click flow\n\nBefore the tag.\n\nAfter it.\n\n#tagclick\n")
for theme in ("light", "dark"):
    (root / f"Link look {theme}.md").write_text(f"# Link look {theme}\n\nBefore the {theme} link.\n\n[Example site](https://example.com/look)\n\nAfter it.\n")
(root / "Day drop flow.md").write_text("# Day drop flow\n\n- [ ] Daydrop task\n\t- Daydrop child\n\nDaydrop stays.\n")
(root / "Projects").mkdir(exist_ok=True)
shutil.copy(root / "Card flow" / "Harbor report.pdf", root / "Projects" / "Files flow brief.pdf")
# Agents live (AgentLiveFlowUITests): the notes ci/flow-agent.py writes and shows.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-agent.py", "seed", root], check=True)
# Tasks shared with agents (SharedTaskFlowUITests): vaults of their own, so nothing else is in Today,
# and one per flow, since one of them changes the tasks and the tests can't write a note back.
day = datetime.date.today().isoformat()
for name in ("shared-tasks", "shared-tasks-changed"):
    shared = root.parent / f"{name}-vault"
    (shared / "Projects").mkdir(parents=True, exist_ok=True)
    (shared / "Projects" / "Atlas.md").write_text(f"""# Atlas

- [?] Send the proposal to Lume @ada [[{day}]] #approve ^t7k2m9
    - Three plans, yearly price first. See [[Price list]]
    - Then: send it from the shared inbox
    - {day} 08:40Z, ada: The draft is ready, 12% off on the yearly plan
- [/] Compare three suppliers @linus [[{day}]] ^q5n4d2
    - {day} 07:30Z, linus: Two quotes in, waiting for the third
- [ ] Check the invoices @ada [[{day}]] ^i1a1a1
- [ ] Tag the interviews @ada [[{day}]] ^i2b2b2
- [ ] Update the changelog @grace [[{day}]] ^i3c3c3
- [ ] Call the bank [[{day}]]
- [ ] A line of an old checklist
""")
    (shared / "Price list.md").write_text("# Price list\n\nThree plans.\n")
    flow_env(f"KORE_UITEST_{name.replace('-', '_').upper()}_VAULT", shared)
# Search ranking (SearchFlowUITests): a vault of its own, so nothing else matches the quote.
rank = root.parent / "rank-vault"
subprocess.run([sys.executable, pathlib.Path(__file__).resolve().parents[2] / "ios-native/ci/make-rank-vault.py", rank], check=True)
flow_env("KORE_UITEST_RANK_VAULT", rank)
# The types X and Readwise, no icon in their notes (TypeFlowUITests): a vault of its own,
# so no other flow finds two more types.
logos = root.parent / "logo-vault"
(logos / "tags").mkdir(parents=True, exist_ok=True)
for tag, title in (("x", "Lantern post"), ("readwise", "Lantern book")):
    (logos / "tags" / f"{tag}.md").write_text("---\nkore: tag\n---\n")
    (logos / f"{title}.md").write_text(f"---\ntags: [{tag}]\n---\n# {title}\nA few words.\n")
flow_env("KORE_UITEST_LOGO_VAULT", logos)
# The rules for agents (AgentRulesFlowUITests): a vault with none, and one with the memory kit's.
bare, ruled = root.parent / "rules-vault", root.parent / "kit-rules-vault"
bare.mkdir(exist_ok=True)
(bare / "Harbour.md").write_text("# Harbour\n\nThe boats leave at nine.\n")
(ruled / "System/identity").mkdir(parents=True, exist_ok=True)
(ruled / "System/identity/USER.md").write_text("# User\n\nAda keeps the boats.\n")
(ruled / "AGENTS.md").write_text("---\ncyber_brain: \"0.7\"\npaths:\n  system: System\n---\n\n<!-- cyber-brain:begin v0.7 -->\n# AGENTS.md\n\n"
    + "".join(f"{n}. Step {n} of the kit.\n" for n in range(1, 61)) + "<!-- cyber-brain:end -->\n")
flow_env("KORE_UITEST_RULES_VAULT", bare)
flow_env("KORE_UITEST_KIT_RULES_VAULT", ruled)
# A page saved from Chrome (CaptureFlowUITests): the note that sets ci/flow-capture.py off.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-capture.py", "seed", root], check=True)
# Kore in Cursor (CursorFlowUITests): the note, and the config ci/flow-cursor.py reads.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-cursor.py", "seed", root], check=True)
# Claude Code in the chat (ClaudeCodeFlowUITests): two notes, and a stand-in `claude` that tries what it may not.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-claude.py", "seed", root], check=True)
# What's new (WhatsNewFlowUITests): two versions with a picture for each highlight, and one before them.
releases = root.parent / "release-notes"
picture = pathlib.Path(__file__).resolve().parents[1] / "WhatsNew/0.2.50.jpg"
for version, slugs in {"0.2.2": ["find-in-the-note", "drop-a-tab"], "0.2.1": ["quieter-chat"]}.items():
    (releases / "WhatsNew" / version).mkdir(parents=True, exist_ok=True)
    for name in (f"{slug}-{scheme}.jpg" for slug in slugs for scheme in ("light", "dark")):
        shutil.copy(picture, releases / "WhatsNew" / version / name)
(releases / "CHANGELOG.md").write_text("## 0.2.2 (2026-12-02)\n\n### New\n- **[Search] Find in the note:** a bar of its own, with how many matches there are and which one you are on.\n- **[SplitRight] Drop a tab:** drag it onto a pane.\n- **[Bot] No picture yet:** told on the last page.\n\n### Fixed\n- The cursor no longer jumps.\n\n## 0.2.1 (2026-12-01)\n\n### New\n- **[Chat] Quieter chat:** choose which models the menu shows.\n\n## 0.2.0\n\n### Fixed\n- A date reads as you wrote it.\n")
flow_env("KORE_UITEST_RELEASES", releases)
# Activity undo (ActivityUndoFlowUITests): an agent renames a note, then a new note takes the old name.
def git(*args):
    subprocess.run(["git", "-C", str(root), "-c", "user.name=Kore", "-c", "user.email=kore@example.invalid", *args], check=True)


(root / "Undo flow.md").write_text("# Undo flow\n\nWritten before the agent.\n")
git("add", "-A")
git("commit", "-qm", "Kore sync")
# What agents wrote this week and why (AgentInkFlowUITests), as the backup
# commits it. Before the rename: the newest sitting is ActivityUndoFlowUITests'.
week = root / "Agentweek flow"
week.mkdir(exist_ok=True)
plan = "# %s\n\nThe launch plan.\n\n- Beta on Friday\n"
for name in ("Agentwhy flow", "Agentback flow"):
    (week / f"{name}.md").write_text(plan % name)
# The other ways a table is written: no outer pipes, sides, breaks (NoteTableFlowUITests).
(root / "Table shapes.md").write_text("# Table shapes\n\nBed | Plant | Water\n--- | --- | ---\n1 | [[Movedflow guide|The mint]] | daily\n2 | Sage | weekly\n\nWhat they cost:\n\n| Plant | Seen | Cost |\n|:---|:---:|---:|\n| Mint | yes | 4.50 |\n| Sage | no | 12.00 |\n\nWhat goes where:\n\n| Bed | Plants | Why |\n|---|---|---:|\n| 1 | mint<br>sage<br>thyme | they like the same water |\n| 2 | roses | the wall keeps the wind away from them all winter, and the morning sun reaches them first |\n\nUnder the tables.\n")
# More columns than the page holds: it scrolls sideways (NoteTableFlowUITests).
months = ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"]
harvest = lambda name, first: f"| {name} | " + " | ".join(f"{first + 13 * month}.50" for month in range(12)) + " |\n"
(root / "Harvest table.md").write_text("# Harvest table\n\nBaskets a month.\n\n| Bed | " + " | ".join(months) + " |\n|---|" + "---:|" * 12 + "\n" + "".join(harvest(f"bed {bed}", 112 + 97 * bed) for bed in range(1, 16)) + "\nUnder the table.\n")
# A table wider than the page, all the agent's: its words wrap inside their columns.
# Outside the folder: ••• lists the newest three agents there, and it has its three.
beds = "# Agenttable flow\n\nWhat a season of the garden takes.\n\n%sWater them in the evening.\n"
table = "| Beds planted by the end of spring | Seedlings for a whole season | Baskets picked by early autumn |\n|---|---|---|\n| 4 | 48 | 12 |\n| 6 | 72 | 18 |\n| 8 | 96 | 24 |\n| about 11 | about 130 | 33 |\n\n"
(root / "Agenttable flow.md").write_text(beds % "")
# A table taller than the page, the owner's but for one row far down.
tall = "# Agenttall flow\n\nEvery bed of the garden.\n\n| Bed | Seedlings | Place |\n|---|---|---|\n" + "".join(f"| Bed {n} | {n * 6} | North wall |\n" for n in range(1, 81)) + "\nWater them in the evening.\n"
(root / "Agenttall flow.md").write_text(tall)
git("add", "-A")
git("commit", "-qm", "Kore sync")
for agent, why, name, text in [
    ("Claude", "You asked who still has to send a logo", "Agentwhy flow", plan % "Agentwhy flow" + "- Ask Giulia for the logos\n- Book the demo room\n"),
    ("Codex", None, "Agentmade flow", "# Agentmade flow\n\nThe press list, one name a line.\n"),
    ("Codex", None, "Agentlist flow", "# Agentlist flow\n\nWho gets the beta.\n"),
    ("ChatGPT", None, "Agenttable flow", beds % table),
    ("ChatGPT", None, "Agenttall flow", tall.replace("| Bed 50 | 300 | North wall |", "| Bed 50 | 300 | South wall |")),
    ("Gemini", "The demo needs a room", "Agentback flow", plan % "Agentback flow" + "- Book the demo room\n"),
]:
    ((root if name.startswith("Agentta") else week) / f"{name}.md").write_text(text)
    git("add", "-A")
    git("commit", "-q", f"--date={int(time.time()) - 7200} +0000", "-m", f"Update {name}", "-m", f"Kore-Agent: {agent}" + (f"\nKore-Why: {why}" if why else ""))
git("mv", "Undo flow.md", "Undo flow moved.md")
git("commit", "-qm", "Rename", "-m", "Kore-Agent: Flow agent")
(root / "Undo flow.md").write_text("# Undo flow\n\nA new note at the old name.\n")
# An agent's lines with the owner's under them, which its undo leaves.
guests = "# Guests flow\n\n- Ada\n"
for text, trailers in ((guests, []), (guests + "- Grace\n- Alan\n", ["-m", "Kore-Agent: Guests agent\nKore-Why: Added who said yes"])):
    (root / "Guests flow.md").write_text(text)
    git("add", "Guests flow.md")
    git("commit", "-q", f"--date={int(time.time()) - 3600} +0000", "-m", "Update Guests flow", *trailers)
(root / "Guests flow.md").write_text(guests + "- Grace\n- Alan\n- Mum, from me\n")
# Live pages (LivePageFlowUITests): someone met every week until three months
# ago, the page that shows it, and one whose script fails.
for back in range(4):
    met = datetime.date.today() - datetime.timedelta(days=120 - 7 * back)
    (root / "Knowledge" / f"Flow call {back + 1}.md").write_text(
        f"---\ndate: {met}\ntags: [type/meeting]\n---\n# Flow call {back + 1}\n\nWe looked at the numbers.\n\nNadia Flow asked for plan {back + 1}.\n")
(root / "Knowledge" / "Nadia Flow.md").write_text("---\ntags: [type/person]\nrole: Designer\n---\n# Nadia Flow\n\nRuns the studio.\n")
# Projects that meetings stopped naming, for the page the chat makes. By link:
# a name of one word is a word like any other (NameFinder).
for weeks, names in ((24, "[[Garden]] and [[Orbit]]"), (21, "[[Orbit]]"), (17, "[[Garden]]"), (14, "[[Orbit]]"), (12, "[[Garden]] and [[Orbit]]"), (9, "[[Orbit]]"), (7, "[[Garden]]"), (5, "[[Garden]]")):
    met = datetime.date.today() - datetime.timedelta(days=7 * weeks + 1)
    (root / "Knowledge" / f"Weekly sync {weeks}.md").write_text(f"---\ndate: {met}\ntags: [type/meeting]\n---\n# Weekly sync {weeks}\n\nWe talked about {names}.\n")
(root / "Pages").mkdir(exist_ok=True)
shutil.copy(pathlib.Path(__file__).resolve().parents[3] / "skills/kore-pages/people.html", root / "Pages" / "People.html")
(root / "Pages" / "Failing.html").write_text("""<!doctype html><meta name="kore:page" content='{"name":"Failing page","reads":{"daily":true}}'><h1>Half a page</h1><script>drawTheRest()</script>\n""")
# A page that ticks a task and changes a status, and the project it does it to.
shutil.copy(pathlib.Path(__file__).resolve().parents[2] / "ios-native/ci/live-page-acting.html", root / "Pages" / "Project desk.html")
(root / "Knowledge" / "Booking flow.md").write_text("---\ntags: [project]\nstatus: Active\n---\n# Booking flow\n\nSold to gyms.\n\n- [ ] Tell Leo the yearly price\n")
# What a person renames and trashes by hand (FileChangesFlowUITests): a live page, a canvas and the note that links to it.
(root / "Pages" / "Quietflow.html").write_text("""<!doctype html><meta name="kore:page" content='{"name":"Quietflow","reads":{"types":["project"]}}'><h1>Quietflow</h1>""")
(root / "Knowledge" / "Quayflow.canvas").write_text(json.dumps({"nodes": [{"id": "1", "type": "text", "text": "Moor here", "x": 0, "y": 0, "width": 240, "height": 80}], "edges": []}))
(root / "Knowledge" / "Quayflow plan.md").write_text("# Quayflow plan\n\nSee [[Knowledge/Quayflow.canvas]].\n")
# A personality whose model was written by hand (OwnAgentsFlowUITests), in a vault of its own: its folder would move the sidebar's others.
quill = root.parent / "personality-vault" / "agents" / "quillflow"
quill.mkdir(parents=True, exist_ok=True)
(quill / "soul.md").write_text("---\nprovider: google\nmodel: gemini-3-pro\n---\n\n# Quillflow\n\nYou write.\n")
(quill / "memory.md").write_text("# Quillflow\n")
flow_env("KORE_UITEST_PERSONALITY_VAULT", root.parent / "personality-vault")
# A type with a field of every kind (PropertyRowsFlowUITests), and a note of it per test and theme with only its text filled in.
(root / "tags").mkdir(exist_ok=True)
fields = [("quay", "Quay", "text"), ("holder", "Holder", "text"), ("depth", "Depth", "number"), ("until", "Until", "date"),
          ("stage", "Stage", "select"), ("papers", "Papers", "relations"), ("insured", "Insured", "checkbox")]
(root / "tags" / "berth.md").write_text("---\nkore: tag\nproperties:\n" + "".join(
    f"  - key: {key}\n    name: {name}\n    type: {kind}\n" + ("    options: [Booked, Moored, Left]\n" if kind == "select" else "")
    for key, name, kind in fields) + "---\n# berth\n")
for name in ("light", "dark", "mouse", "calendar"):
    (root / f"Berth flow {name}.md").write_text(f"---\ntags: [berth]\nquay: Dock\nagent:\n---\n# Berth flow {name}\n\nThe berth is ready.\n")
# A note edited on two devices at once, markers and all (KeptNotesFlowUITests).
(root / "Conflict flow.md").write_text("""# Conflict flow

Three chapters, one per season.

<<<<<<< this device
The test print is on January 12, at the studio.
=======
The test print is on January 14. The printer called.
>>>>>>> other device

Ask about the winter routes.

<<<<<<< this device
=======
Bring twelve copies and the tape.
>>>>>>> other device
""")
# The same on today's note, in a vault of its own: the day of the shared one has other flows' words.
days = root.parent / "day-vault"
(days / "daily").mkdir(parents=True, exist_ok=True)
(days / "daily" / daily.name).write_text("Morning walk.\n\n<<<<<<< this device\nCall Ada.\n=======\nWrite to Ada.\n>>>>>>> other device\n")
flow_env("KORE_UITEST_DAY_VAULT", days)
# A note linked from a typed note, a day and the end of a long log, and named by a letter (BacklinksFlowUITests). One per theme.
for theme, day in (("light", "2025-03-04"), ("dark", "2025-03-05")):
    home = f"Moorflow plan {theme}"
    (root / f"{home}.md").write_text(f"# {home}\n\nWhat the quay needs before winter.\n")
    (root / f"Ropeflow list {theme}.md").write_text(f"---\ntags: [berth]\n---\n# Ropeflow list {theme}\n\n- [ ] Splice the lines for [[{home}]]\n- [x] Count the ropes in [[{home}|the plan]]\n\nNothing else yet.\n")
    (root / f"Tideflow log {theme}.md").write_text(f"# Tideflow log {theme}\n\n" + "".join(f"Tide {n}, nothing to report.\n\n" for n in range(1, 81)) + f"High water moved [[{home}]] by a week.\n")
    (root / "daily" / f"{day}.md").write_text(f"# {day}\n\nWalked the quay with [[{home}]] in hand.\n")
    (root / f"Sailflow letter {theme}.md").write_text(f"# Sailflow letter {theme}\n\nThe moorflow plan {theme} is ready to sign.\n")
# A project with a relation of its own, one written in another note, a link in its text and one with no note yet (NearGraphPageFlowUITests). One per theme.
for theme in ("light", "dark"):
    home = f"Atlasflow {theme}"
    (root / f"{home}.md").write_text(f'---\nowner: "[[Adaflow {theme}]]"\n---\n# {home}\n\nMaps that work offline, after the [[Guideflow {theme}]] and before the [[Unwritten {theme}]].\n')
    (root / f"Adaflow {theme}.md").write_text(f"# Adaflow {theme}\n\nDraws the maps, from [[Cityflow {theme}]].\n")
    (root / f"Cityflow {theme}.md").write_text(f"# Cityflow {theme}\n\nWhere the studio is.\n")
    (root / f"Guideflow {theme}.md").write_text(f"# Guideflow {theme}\n\nHow to mark a trail.\n")
    (root / f"Callflow {theme}.md").write_text(f'---\nproject: "[[{home}]]"\n---\n# Callflow {theme}\n\nWhat a season costs.\n')
# Four subjects of 40 notes held together by their links, in folders that cut across three of them, with some links from one to the next (GraphMapFlowUITests). In a vault of its own: every other flow counts the notes of the shared one.
mapped = root.parent / "map-vault"
for subject, name in enumerate(("Harbor", "Orchard", "Bakery", "Museum")):
    for n in range(40):
        title = name if n == 0 else f"{name} {n}"
        links = ([name] if n else []) + ([f"{name} {n // 2}"] if n > 1 else [])
        if subject and 1 <= n <= 4 * subject:
            links.append(f"{('Harbor', 'Orchard', 'Bakery')[subject - 1]} {n}")
        folder = mapped / ("Work/Museum" if name == "Museum" else ("Work/Notes", "Home/Notes")[n % 2])
        folder.mkdir(parents=True, exist_ok=True)
        kind = "person" if n % 5 == 1 else "project" if n % 5 == 2 else None
        (folder / f"{title}.md").write_text((f"---\ntags: [{kind}]\n---\n" if kind else "") + f"# {title}\n\n" + "".join(f"See [[{link}]].\n" for link in links))
# Notes nothing leads to: one names another note, one has a link to a note not yet written.
(mapped / "Home" / "Ferry times.md").write_text("# Ferry times\n\nAsk at the Orchard before noon.\n")
(mapped / "Home" / "Packing.md").write_text("# Packing\n\nTwo coats, and the [[Winter list]].\n")
(mapped / "Home" / "Umbrella.md").write_text("# Umbrella\n\nLeft on the train.\n")
flow_env("KORE_UITEST_MAP_VAULT", mapped)
# Vaults and folders made, switched and left (VaultCareFlowUITests): a shelf of small
# vaults, the ones this Mac opened before (one is gone), and a folder of its own.
shelf = root.parent / "flow-shelf"
known = [("Harbor vault", "Harbor ledger"), ("Quay vault", "Quay ledger")]
for name, note in known:
    (shelf / name).mkdir(parents=True, exist_ok=True)
    (shelf / name / f"{note}.md").write_text(f"# {note}\n\nOnly in {note}.\n")
(root / "Shelfflow").mkdir(exist_ok=True)
(root / "Shelfflow" / "Shelf note.md").write_text("# Shelf note\n\nOn the shelf.\n")
# What stands for this Mac's own: its recent vaults (a test build's list, RecentVaults), an agent's skill. Never written outside CI.
if os.environ.get("CI") == "true":
    recent = pathlib.Path.home() / "Library/Application Support/kore/recent-graphs.test-build.json"
    recent.parent.mkdir(parents=True, exist_ok=True)
    before = json.loads(recent.read_text()) if recent.exists() else []
    opened = [{"root": str(shelf / name), "name": name, "openedMs": int(time.time() * 1000)} for name in ("Harbor vault", "Quay vault", "Sunk vault")]
    # First, as the ones opened last: the page lists five, and the unit tests leave vaults of their own.
    recent.write_text(json.dumps(opened + before))
    skill = pathlib.Path.home() / ".gemini/skills/tide-tables/SKILL.md"
    skill.parent.mkdir(parents=True, exist_ok=True)
    skill.write_text("---\nname: tide-tables\ndescription: When the harbour asks for the tides\n---\n\nHigh water comes first.\n")
    flow_env("KORE_UITEST_SHELF", shelf)
    # The repository ci/flow-web.py's GitHub names: git reads it from here.
    kept = root.parent / "github"
    notes = kept / "harbour-notes"
    notes.mkdir(parents=True, exist_ok=True)
    (notes / "Beacon ledger.md").write_text("# Beacon ledger\n\nOnly in Beacon ledger.\n")
    made = ["git", "-C", notes, "-c", "user.name=Flow", "-c", "user.email=flow@example.com"]
    for step in (["init", "-q", "-b", "main"], ["add", "-A"], ["commit", "-q", "-m", "Beacon ledger"], ["config", "receive.denyCurrentBranch", "ignore"]):
        subprocess.run(made + step, check=True)
    (kept / "gitconfig").write_text(f'[url "{notes}"]\n\tinsteadOf = https://github.com/octoflow/harbour-notes.git\n')
    flow_env("KORE_UITEST_GITCONFIG", kept / "gitconfig")
    flow_env("KORE_UITEST_LIBRARY", skill)
# Pages no other flow opens (PagesParityFlowUITests): a chain of links, a link to ci/flow-web.py's
# page, a template and the note it goes in, a type and its CSV, tasks by day.
flow_env("KORE_UITEST_WEB", "http://127.0.0.1:8792")
for name, words in (("one", "On to [[Chainflow two]]."), ("two", "On to [[Chainflow three]]."), ("three", "The end of the chain.")):
    (root / f"Chainflow {name}.md").write_text(f"# Chainflow {name}\n\n{words}\n")
(root / "Browserflow note.md").write_text("# Browserflow note\n\n[tide page](http://127.0.0.1:8792/tide)\n\nAfter the link.\n")
(root / "templates").mkdir(exist_ok=True)
(root / "templates" / "tideplan.md").write_text("Plan of {{title}}, made {{date:iso}}.\n")
(root / "Templateflow page.md").write_text("# Templateflow page\n\nBefore the template.\n")
(root / "tags" / "ferry.md").write_text("---\nkore: tag\nproperties:\n  - key: harbour\n    name: Harbour\n    type: text\n  - key: seats\n    name: Seats\n    type: number\n---\n# ferry\n")
# A type another builds on, a property whose key changes, and a note exported as a page (PagesParityFlowUITests).
(root / "tags" / "vessel.md").write_text("---\nkore: tag\n---\n# vessel\n")
(root / "tags" / "tugflow.md").write_text("---\nkore: tag\nextends: [vessel]\n---\n# tugflow\n")
(root / "Vesselflow plain.md").write_text("---\ntags: [vessel]\n---\n# Vesselflow plain\n")
(root / "Vesselflow tug.md").write_text("---\ntags: [tugflow]\n---\n# Vesselflow tug\n")
(root / "tags" / "buoy.md").write_text("---\nkore: tag\nproperties:\n  - key: colour\n    name: Colour\n    type: text\n---\n# buoy\n")
(root / "Buoyflow red.md").write_text("---\ntags: [buoy]\ncolour: red\n---\n# Buoyflow red\n")
# A type to remove, and put back (RemoveTypeFlowUITests).
(root / "tags" / "lantern.md").write_text("---\nkore: tag\nproperties:\n  - key: glow\n    name: Glow\n    type: text\n---\n# lantern\n")
for name in ("red", "green"):
    (root / f"Lanternflow {name}.md").write_text(f"---\ntags: [lantern]\nglow: {name}\n---\n# Lanternflow {name}\n")
(root / "Exportflow page.md").write_text("---\nstatus: Exportflow secret\n---\n# Exportflow page\n\nExportflow words, **bold** too.\n\n| Quay | Boats |\n| --- | --- |\n| North | 3 |\n\n![](attachments/flow-a.png)\n")
(root / "Morning ferry.md").write_text('---\ntags: [ferry]\nharbour: "North, by the crane"\nseats: 120\n---\n# Morning ferry\n')
(shelf / "night-ferries.csv").write_text("Title,Harbour,Seats\nNight ferry,Kestrel quay,40\nLate ferry,Gull quay,25\n")
today, tomorrow = (datetime.date.today() + datetime.timedelta(days=days) for days in (0, 1))
(root / "Dockflow tasks.md").write_text(f"# Dockflow tasks\n\n- [ ] Paint the dockflowhull #dockflow [[{today}]]\n- [ ] Rig the dockflowmast #dockflow [[{tomorrow}]]\n- [x] Order the dockflowrope #dockflow ^dk0001\n")
(root / "Sailflow tasks.md").write_text(f"# Sailflow tasks\n\n- [ ] !! Patch the sailflowjib #sailflow [[{today}]]\n- [ ] ! Oil the sailflowboom #sailflow\n- [ ] Scrape the sailflowkeel #sailflow @ada\n")
# What Kore Cloud keeps (CloudKeepsFlowUITests): a note with an earlier version, and a vault kept in Obsidian.
(root / "Versionflow brief.md").write_text("# Versionflow brief\n\nWhat the team agreed.\n")
obsidian = root.parent / "obsidian-vault"
(obsidian / ".obsidian").mkdir(parents=True, exist_ok=True)
(obsidian / ".obsidian" / "daily-notes.json").write_text('{"folder": "Journal", "format": "YYYY-MM-DD"}')
(obsidian / ".obsidian" / "templates.json").write_text('{"folder": "Forms"}')
(obsidian / "Anchor.md").write_text("# Anchor\n\nWhere it holds.\n")
flow_env("KORE_UITEST_OBSIDIAN_VAULT", obsidian)
# Agents of the person's own (OwnAgentsFlowUITests): the Codex of ci/flow-codex.py, and what the model of ci/flow-web.py forgets.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-codex.py", "seed", root], check=True)
(root / "Memoryflow harbour.md").write_text("# Memoryflow harbour\n\n- The memoryflow siren sounds at noon.\n- The memoryflow lamp is green.\n")
