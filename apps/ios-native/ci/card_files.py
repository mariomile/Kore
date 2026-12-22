"""A folder with one of every kind of file, and notes with something to show, for
the tests of the cards view on the Mac and the iPhone. Everything is invented."""
import json, pathlib, shutil, struct, zlib

here = pathlib.Path(__file__).resolve().parent
POST = '![](https://x.com/harborwatch/status/1868000000000000001)<!-- {"snapshot":{"kind":"x-post","data":{"id":"1868000000000000001","createdAt":"2026-12-17T09:30:00.000Z","author":{"name":"Harbor Watch","handle":"harborwatch"},"body":[{"type":"text","text":"Low tide at six. The long pier is open again."}]}}} -->'
PROSE = " T* ".join(f"({line}) Tj" for line in ["The harbor opens to small boats in April. This report", "collects the work left on the piers, what each one", "costs, and the order we suggest.", "", "Pier one needs new boards along its whole length.", "Pier two is sound; its lights are not. Pier three", "waits for the spring tide."] * 4)


def page(path, width, height, ops):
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
    path.write_bytes(out + b"xref\n0 %d\n0000000000 65535 f \n" % (len(parts) + 1) + table
                               + b"trailer<</Size %d/Root 1 0 R>>\nstartxref\n%d\n%%%%EOF" % (len(parts) + 1, len(out)))


def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xffffffff)


def picture(path, width, height, ink):
    body = b"".join(b"\x00" + b"".join(bytes(ink(x / width, y / height)) for x in range(width)) for y in range(height))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(body)) + chunk(b"IEND", b""))


def write(cards):
    cards.mkdir(parents=True, exist_ok=True)
    page(cards / "Harbor report.pdf", 595, 842, f"BT /F2 34 Tf 60 740 Td (Harbor report) Tj ET BT /F1 16 Tf 60 706 Td (Spring works, piers one to three) Tj ET 0.13 0.42 0.62 rg 60 560 475 110 re f 0 g BT /F1 18 Tf 26 TL 60 510 Td {PROSE} ET")
    page(cards / "Launch slides.pdf", 960, 540, "0.09 0.12 0.24 rg 0 0 960 540 re f 1 g BT /F2 72 Tf 80 290 Td (Launch plan) Tj ET BT /F1 32 Tf 80 230 Td (Three weeks, four people) Tj ET 0.98 0.62 0.2 rg 80 120 260 12 re f")
    shutil.copy(here / "card-files/locked.pdf", cards / "Locked contract.pdf")
    (cards / "Damaged scan.pdf").write_bytes(b"%PDF-1.4\nnot a page in sight")
    picture(cards / "Sunrise.png", 480, 300, lambda x, y: (int(250 - 90 * y), int(180 - 60 * y), int(120 + 90 * y)) if (x - .5) ** 2 * 2.6 + (y - .55) ** 2 > .03 else (255, 236, 190))
    picture(cards / "Long screenshot.png", 240, 900, lambda x, y: (232, 236, 244) if int(y * 30) % 3 or x < .1 or x > .9 else (120, 134, 170))
    picture(cards / "x-avatar-cardflow.png", 80, 80, lambda x, y: (60, 140, 130) if (x - .5) ** 2 + (y - .5) ** 2 < .16 else (220, 238, 234))
    (cards / "Landing page.html").write_text("<!doctype html><meta charset=utf-8><style>body{margin:0;font:28px system-ui;background:#f4efe6;color:#26221c}header{background:#26443c;color:#fff;padding:72px 56px}h1{font-size:64px;margin:0 0 12px}main{padding:40px 56px}</style><header><h1>Tide tables</h1>Every harbor, every day.</header><main>Pick a harbor to see its week.</main>")
    (cards / "Budget.csv").write_text("Item,Cost,Paid\nBoards,1200,yes\nLights,340,no\nPaint,95,yes\n")
    (cards / "Parts.zip").write_bytes(b"PK\x05\x06" + b"\x00" * 18)
    clip = here.parents[1] / "macos-native/ci/media/clip.mp4"
    if clip.exists(): shutil.copy(clip, cards / "Pier walk.mp4")
    (cards / "Works board.canvas").write_text(json.dumps({"nodes": [
        {"id": "a", "type": "text", "text": "Boards", "x": 0, "y": 0, "width": 240, "height": 120, "color": "4"},
        {"id": "b", "type": "text", "text": "Lights", "x": 340, "y": 60, "width": 240, "height": 120, "color": "2"},
        {"id": "c", "type": "text", "text": "Paint", "x": 120, "y": 240, "width": 240, "height": 120}], "edges": [{"id": "e", "fromNode": "a", "toNode": "b"}]}))
    (cards / "Pier notes.base").write_text("filters:\n  and:\n    - file.inFolder(\"Card flow\")\nviews:\n  - type: table\n    name: Notes\n    order:\n      - file.name\n      - file.folder\n")
    (cards / "Sunrise walk.md").write_text("# Sunrise walk\n\n![[Sunrise.png]]\n\nOut by **six**, back before the [[Pier costs|market]] opens.\n\n- [x] Pack the camera\n- [ ] Check the tide\n")
    (cards / "Pier costs.md").write_text("# Pier costs\n\nWhat each pier needs, in order.\n\n| Pier | Work | Cost |\n|---|---|---|\n| One | Boards | 1200 |\n| Two | Lights | 340 |\n\n> Pier three waits for the tide.\n\n" + "The crew works from the shore out, one pier a week. " * 12 + "\n")
    (cards / "Saved post.md").write_text("# Saved post\n\n" + POST + "\n")
