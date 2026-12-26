#!/bin/bash
# The made-up vault every Mac check opens: the iPhone's synthetic vault, a
# type with its views, a Git history, and the note the screenshots draw.
#
#   ci/seed-vault.sh <vault folder>
#
# A flow's own notes go in ci/seed-flows.py, never here or in the workflow.
set -euo pipefail
vault="${1:?usage: seed-vault.sh <vault folder>}"
cd "$(dirname "$0")/.."
python3 ../ios-native/ci/make-vault.py "$vault"
python3 ci/seed-types.py "$vault"
# A Git history, so the rail's History has versions to list.
g() { git -C "$vault" -c user.name=Kore -c user.email=kore@example.invalid "$@"; }
g init -q && g add -A && g commit -qm "Kore sync"
# Mac-only: a callout in the note shot, to check the tinted block.
printf '\n> [!tip] Launch plan\n> Ship to ten teams first, then widen.\n' >> "$vault/Projects/Project Atlas.md"
# And a table and a code block, for the grid and the code colours.
printf '\n| Step | Owner | When |\n| --- | --- | --- |\n| Beta | [[Ada Lovelace]] | Dec 20 |\n| Ten teams | Mario | Jan 8 |\n\n```swift\nlet teams = 10 // first wave\nfunc launch() { print("ship") }\n```\n' >> "$vault/Projects/Project Atlas.md"
g commit -qam "Launch plan callout"
# An icon and a cover on the note shot (a soft gradient PNG, no image tools needed).
python3 - "$vault" <<'PY'
import sys, zlib, struct, pathlib
root = pathlib.Path(sys.argv[1]); w, h = 960, 320
rows = b"".join(b"\x00" + bytes(c for x in range(w) for c in (int(120 + 80 * x / w), int(140 + 60 * y / h), 230)) for y in range(h))
chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
(root / "attachments").mkdir(exist_ok=True); (root / "attachments" / "atlas.png").write_bytes(png)
note = root / "Projects" / "Project Atlas.md"; text = note.read_text() + "\n```collection\ntag: project\n```\n\n![[atlas.png]]\n\n![[Ada Lovelace]]\n"
head = "icon: 🚀\ncover: attachments/atlas.png\n"
note.write_text("---\n" + head + text[4:] if text.startswith("---\n") else "---\n" + head + "---\n" + text)
PY
