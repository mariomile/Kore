"""The notes the end-to-end flows (KoreMacUITests) need, on top of ci/seed-vault.sh:
the test runner can read the vault but not write it.

    python3 ci/seed-flows.py <vault folder>

A new flow adds its notes here, never to the workflow. A flow that needs an
environment variable calls `flow_env(name, value)`: the test reads it as `name`.
"""
import datetime, json, os, pathlib, shutil, sqlite3, struct, subprocess, sys, tempfile, zipfile, zlib


def flow_env(name, value):
    with open(os.environ.get("GITHUB_ENV", os.devnull), "a") as env:
        env.write(f"TEST_RUNNER_{name}={value}\n")


root = pathlib.Path(sys.argv[1]).resolve()
flow_env("KORE_UITEST_VAULT", root)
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
# Diagrams (DiagramFlowUITests): a flowchart, a chart and a formula, drawn with Pele and KaTeX.
(root / "Diagram flow.md").write_text("# Diagram flow\n\nThe plan.\n\n```mermaid\nflowchart LR\n  F[\"Basics\"] --> B1[\"Block 1: read APIs\"]\n  B1 --> B2[\"Block 2: build\"]\n  B2 --> C[\"Cheatsheet\"]\n  classDef base fill:#e8f3ff,stroke:#2563eb,color:#0f172a;\n  class F base;\n```\n\nWhere the time goes.\n\n```mermaid\npie title Week\n  \"Build\" : 45\n  \"Review\" : 30\n  \"Meetings\" : 25\n```\n\n```math\nE = mc^2\n```\n\nThe end.\n")
# Nested tags for the sidebar's tag tree (SidebarFlowUITests).
(root / "Tag tree flow.md").write_text("---\ntags: [domain/product/framework]\n---\n# Tag tree flow\n")
(root / "Tag tree flow two.md").write_text("# Tag tree flow two\n\n#domain/growth\n")
# Replace in vault (ReplaceFlowUITests): two prose matches, one in code, one in a link address.
(root / "Replace flow.md").write_text("# Replace flow\n\nA zebracornflow here and zebracornflow there.\n\n`zebracornflow` in code, [a link](https://x.test/zebracornflow).\n")
# Embedded collection (EmbedFlowUITests): the fence at the note's top, in view.
(root / "Embed flow.md").write_text("# Embed flow\n\n```collection\ntag: project\n```\n\nAfter the view.\n")
# Embed fences (WebEmbedFlowUITests): a link card, an HTML row behind Show, a private note's lock.
(root / "Web embed flow.md").write_text("# Web embed flow\n\nA link:\n\n```embed\nhttps://example.com\n```\n\nSome markup:\n\n```embed\n<div style=\"padding:16px\"><h3>Hello widget</h3><p>Raw HTML in a frame.</p></div>\n```\n\nThe end.\n")
(root / "Private embed flow.md").write_text("---\nprivate: true\n---\n# Private embed flow\n\n```embed\n<div>secret widget</div>\n```\n\nThe end.\n")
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
# Properties panel + drawn title (NoteFieldsFlowUITests): no `# ` line, three fields, one empty.
(root / "Fields flow.md").write_text("---\nowner: Mario\nlanguage: it\nrelated:\n---\nBody of the fields flow.\n")
(root / "Title flow.md").write_text("---\nowner: Mario\n---\nBody of the title flow.\n")
# An episode as the memory writes it (NoteFieldsFlowUITests): a long `runs:` list
# once pushed every other field off the page (Mario 2026-12-21).
runs = "".join(f"  - \"2026-12-21T04:09:{10 + i:02d}Z claude set_properties #{i % 3 + 1}\"\n" for i in range(12))
(root / "Episode flow.md").write_text("---\ntype: episode\nagent: claude\ndate: 2026-12-21\nduration_min: 1\nby: user\nruns:\n" + runs + "---\n# Episode flow\n\nEpisode flow body.\n")
# Block drag (BlockFlowUITests): a note to drop a block into, and one to drag it from.
(root / "Dragflow Target.md").write_text("# Dragflow Target\n\nLanding spot.\n")
(root / "Dragflow Source.md").write_text("# Dragflow Source\n\n- Dragflow block ^dragf1\n\nSee [[#^dragf1]] and [[#^stays1]].\n\nStays here ^stays1\n")
# Signature interactions (SignatureFlowUITests): lines of links to peek, the note
# they name, and two notes to swipe between.
(root / "Peek target.md").write_text("# Peek target\n\nThe peeked note.\n")
links = "\n\n".join(" ".join(["[[Peek target]]"] * 12) for _ in range(14))
(root / "Peek flow.md").write_text("# Peek flow\n\n" + links + "\n")
(root / "Swipe flow alpha.md").write_text("# Swipe flow alpha\n\nSwipeflow alpha body.\n")
(root / "Swipe flow beta.md").write_text("# Swipe flow beta\n\nSwipeflow beta body.\n")
# Missing Tauri flows (MissingFlowsUITests): a note named in another's prose,
# and a project folder note with a section to move a task into.
(root / "Lighthouseflow.md").write_text("# Lighthouseflow\n\nThe lighthouse note.\n")
(root / "Harbor flow.md").write_text("# Harbor flow\n\nWe passed the lighthouseflow at dawn.\n")
(root / "Moveflow").mkdir(exist_ok=True)
(root / "Moveflow" / "Moveflow.md").write_text("# Moveflow\n\n## Next\n\n- [ ] Already planned\n\n## Later\n\nSomeday.\n")
(root / "Moveflow errands.md").write_text("# Moveflow errands\n\n- [ ] Pack the moveflowbox\n")
(root / "Keyflow errands.md").write_text("# Keyflow errands\n\n- [ ] Fold the keyflowmap\n- [ ] Charge the keyflowlamp\n- [ ] Water the keyflowplant\n")
# Tauri's commands (TauriCommandsFlowUITests): two notes side by side, and a private one.
(root / "Pane flow left.md").write_text("# Pane flow left\n\nLeft body.\n")
(root / "Pane flow right.md").write_text("# Pane flow right\n\nRight body.\n")
(root / "Private summary flow.md").write_text("---\nprivate: true\n---\n# Private summary flow\n\nKept here.\n")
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
# Pages inside a note (PageFlowUITests): one page with lines in it, a note to make pages in, a note to move a line to.
(root / "Page flow.md").write_text("# Page flow\n\nThe plan for the spring.\n\n- Trip plan ^page-tr1p01\n  - Book the flights\n  - [ ] Renew the insurance\n  - [x] Pick the dates\n  - Lisbon first, then Porto by train\n  - Pack light\n  - Call the hotel\n- Shopping list\n  - Sunscreen\n\nEverything else can wait.\n")
(root / "Page guard flow.md").write_text("# Page guard flow\n\n- Guard page ^page-gu4rd1\n  - First thing\n  - Hidden marmalade\n\nAfter the card.\n")
(root / "Page find flow.md").write_text("# Page find flow\n\nStart here.\n\n- Found page ^page-f0und1\n  - Hidden tangerine\n\nAfter.\n")
(root / "Page key flow.md").write_text("# Page key flow\n\nStart here.\n")
(root / "Page move target.md").write_text("# Page move target\n\nLanding here.\n")
# Media that plays in the note (MediaFlowUITests): files both ways a line names one, and a YouTube video with moments.
for name in ("clip.mp4", "clip.webm", "memo.m4a"):
    (root / "attachments").mkdir(exist_ok=True); shutil.copy(pathlib.Path(__file__).parent / "media" / name, root / "attachments" / ("flow-" + name))
(root / "Media flow.md").write_text("# Media flow\n\nThe call, recorded:\n\n![Studio call](attachments/flow-memo.m4a)\n\n- [ ] ![[flow-memo.m4a|Call to transcribe]]\n\nThe demo:\n\n![[flow-clip.mp4]]\n\nThe same in WebM:\n\n![[flow-clip.webm]]\n\nThe end.\n")
video = '![](https://www.youtube.com/watch?v=aircAruvnKk)<!-- {"snapshot":{"kind":"youtube-video","data":{"title":"Flow video","author_name":"Flow channel"}}} -->'
moment = "- [%s](https://youtu.be/aircAruvnKk?t=%d) %s\n"
(root / "Video flow.md").write_text("# Video flow\n\n" + video + "\n\n" + moment % ("1:30", 90, "What a neuron is") + moment % ("5:12", 312, "Weights and biases") + "\n" + "\n\n".join(f"Notes on the talk, paragraph {n}." for n in range(1, 60)) + "\n")
# One of every kind of file, and notes with something to show (FileCardFlowUITests). All invented.
cards = root / "Card flow"; cards.mkdir(exist_ok=True)


def flow_pdf(name, width, height, ops):
    """A one-page PDF: `ops` is its content stream, F1 is Helvetica and F2 its bold."""
    stream = ops.encode()
    parts = [b"<</Type/Catalog/Pages 2 0 R>>", b"<</Type/Pages/Kids[3 0 R]/Count 1>>",
             f"<</Type/Page/Parent 2 0 R/MediaBox[0 0 {width} {height}]/Contents 4 0 R/Resources<</Font<</F1 5 0 R/F2 6 0 R>>>>>>".encode(),
             b"<</Length %d>>stream\n%s\nendstream" % (len(stream), stream),
             b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica>>", b"<</Type/Font/Subtype/Type1/BaseFont/Helvetica-Bold>>"]
    out, offsets = b"%PDF-1.4\n", []
    for number, part in enumerate(parts, 1):
        offsets.append(len(out)); out += b"%d 0 obj%s\nendobj\n" % (number, part)
    table = b"".join(b"%010d 00000 n \n" % offset for offset in offsets)
    (cards / name).write_bytes(out + b"xref\n0 %d\n0000000000 65535 f \n" % (len(parts) + 1) + table
                               + b"trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF" % (len(parts) + 1, len(out)))


def flow_picture(name, width, height, ink):
    body = b"".join(b"\x00" + b"".join(bytes(ink(x / width, y / height)) for x in range(width)) for y in range(height))
    (cards / name).write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(body)) + chunk(b"IEND", b""))


prose = " T* ".join(f"({line}) Tj" for line in ["The harbor opens to small boats in April. This report", "collects the work left on the piers, what each one", "costs, and the order we suggest.", "", "Pier one needs new boards along its whole length.", "Pier two is sound; its lights are not. Pier three", "waits for the spring tide."] * 4)
flow_pdf("Harbor report.pdf", 595, 842, f"BT /F2 34 Tf 60 740 Td (Harbor report) Tj ET BT /F1 16 Tf 60 706 Td (Spring works, piers one to three) Tj ET 0.13 0.42 0.62 rg 60 560 475 110 re f 0 g BT /F1 18 Tf 26 TL 60 510 Td {prose} ET")
flow_pdf("Launch slides.pdf", 960, 540, "0.09 0.12 0.24 rg 0 0 960 540 re f 1 g BT /F2 72 Tf 80 290 Td (Launch plan) Tj ET BT /F1 32 Tf 80 230 Td (Three weeks, four people) Tj ET 0.98 0.62 0.2 rg 80 120 260 12 re f")
shutil.copy(pathlib.Path(__file__).parent / "media" / "locked.pdf", cards / "Locked contract.pdf")
(cards / "Damaged scan.pdf").write_bytes(b"%PDF-1.4\nnot a page in sight")
flow_picture("Sunrise.png", 480, 300, lambda x, y: (int(250 - 90 * y), int(180 - 60 * y), int(120 + 90 * y)) if (x - .5) ** 2 * 2.6 + (y - .55) ** 2 > .03 else (255, 236, 190))
flow_picture("Long screenshot.png", 240, 900, lambda x, y: (232, 236, 244) if int(y * 30) % 3 or x < .1 or x > .9 else (120, 134, 170))
flow_picture("x-avatar-cardflow.png", 80, 80, lambda x, y: (60, 140, 130) if (x - .5) ** 2 + (y - .5) ** 2 < .16 else (220, 238, 234))
(cards / "Landing page.html").write_text("<!doctype html><meta charset=utf-8><style>body{margin:0;font:28px system-ui;background:#f4efe6;color:#26221c}header{background:#26443c;color:#fff;padding:72px 56px}h1{font-size:64px;margin:0 0 12px}main{padding:40px 56px}</style><header><h1>Tide tables</h1>Every harbor, every day.</header><main>Pick a harbor to see its week.</main>")
(cards / "Budget.csv").write_text("Item,Cost,Paid\nBoards,1200,yes\nLights,340,no\nPaint,95,yes\n")
(cards / "Parts.zip").write_bytes(b"PK\x05\x06" + b"\x00" * 18)
shutil.copy(pathlib.Path(__file__).parent / "media" / "clip.mp4", cards / "Pier walk.mp4")
(cards / "Works board.canvas").write_text(json.dumps({"nodes": [
    {"id": "a", "type": "text", "text": "Boards", "x": 0, "y": 0, "width": 240, "height": 120, "color": "4"},
    {"id": "b", "type": "text", "text": "Lights", "x": 340, "y": 60, "width": 240, "height": 120, "color": "2"},
    {"id": "c", "type": "text", "text": "Paint", "x": 120, "y": 240, "width": 240, "height": 120}], "edges": [{"id": "e", "fromNode": "a", "toNode": "b"}]}))
(cards / "Pier notes.base").write_text("filters:\n  and:\n    - file.inFolder(\"Card flow\")\nviews:\n  - type: table\n    name: Notes\n    order:\n      - file.name\n      - file.folder\n")
(cards / "Sunrise walk.md").write_text("# Sunrise walk\n\n![[Sunrise.png]]\n\nOut by **six**, back before the [[Peek target|market]] opens.\n\n- [x] Pack the camera\n- [ ] Check the tide\n")
(cards / "Pier costs.md").write_text("# Pier costs\n\nWhat each pier needs, in order.\n\n| Pier | Work | Cost |\n|---|---|---|\n| One | Boards | 1200 |\n| Two | Lights | 340 |\n\n> Pier three waits for the tide.\n\n" + "The crew works from the shore out, one pier a week. " * 12 + "\n")
(cards / "Saved post.md").write_text("# Saved post\n\n" + post + "\n")
# Agents live (AgentLiveFlowUITests): the notes ci/flow-agent.py writes and shows.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-agent.py", "seed", root], check=True)
# A page saved from Chrome (CaptureFlowUITests): the note that sets ci/flow-capture.py off.
subprocess.run([sys.executable, pathlib.Path(__file__).parent / "flow-capture.py", "seed", root], check=True)
# Activity undo (ActivityUndoFlowUITests): an agent renames a note, then a new note takes the old name.
def git(*args):
    subprocess.run(["git", "-C", str(root), "-c", "user.name=Kore", "-c", "user.email=kore@example.invalid", *args], check=True)


(root / "Undo flow.md").write_text("# Undo flow\n\nWritten before the agent.\n")
git("add", "-A")
git("commit", "-qm", "Kore sync")
git("mv", "Undo flow.md", "Undo flow moved.md")
git("commit", "-qm", "Rename", "-m", "Kore-Agent: Flow agent")
(root / "Undo flow.md").write_text("# Undo flow\n\nA new note at the old name.\n")
