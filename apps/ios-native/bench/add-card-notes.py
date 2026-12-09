#!/usr/bin/env python3
"""Adds notes that exercise the All notes grid cards to a synthetic vault:
a daily note that starts with a word then a list, a note of bare links, a
captured X post (avatar file missing, so the initials show), a table, a
note with a picture, and a note with nothing past its title.

    python3 bench/add-card-notes.py <vault>
"""
import os, struct, sys, zlib

vault = sys.argv[1]

def write(path, text):
    full = os.path.join(vault, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)

def png(path, w, h):
    rows = b"".join(b"\x00" + b"".join(bytes((x * 255 // w, 120, 255 - y * 255 // h)) for x in range(w)) for y in range(h))
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data) & 0xFFFFFFFF)
    data = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows)) + chunk(b"IEND", b"")
    full = os.path.join(vault, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "wb") as f:
        f.write(data)

write("daily/2026-12-07.md", "Test\n\n- Pick up the keys at nine\n- [ ] Send the deposit\n- [x] Book the viewing\n\nLong walk by the river after lunch, then a call about the lease.\n")
write("Inbox/Links.md", "# Links\n\n- https://example.com\n- https://lnkd.in/dExample\n\nhttps://www.iana.org/help/example-domains\n")
write("Inbox/X posts.md", "# X posts\n\n- ![|40](x-avatar-adalabs.jpg) **Ada Labs** [@adalabs](https://x.com/adalabs) [8 Dec 2026](https://x.com/adalabs/status/1) [[X posts]]\n\n  > Small tools beat big plans. Ship the smallest version that works, then listen.\n  >\n  > Second paragraph of the post.\n")
write("Inbox/Flat shortlist.md", "# Flat shortlist\n\n| Flat | Rent | Area |\n|---|---|---|\n| Rua A | 1200 | Alfama |\n| Rua B | 1350 | Graça |\n| Rua C | 1100 | Arroios |\n\nVisit the first two on Saturday.\n")
png("attachments/view.png", 160, 100)
write("Inbox/View from the flat.md", "# View from the flat\n\n![](attachments/view.png)\n\nMorning light over the roofs. #places\n")
write("Inbox/Empty idea.md", "# Empty idea\n")
