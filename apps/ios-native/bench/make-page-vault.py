#!/usr/bin/env python3
"""The synthetic vault the note-page review uses (KoreNativeUITests/PageTests):
ci/make-vault.py plus a long, real-shaped project note (properties, outline,
callout, table, picture, tasks with dates, times, repeats and priorities),
daily lines that link to it with task metadata, and a note long enough to
scroll. No real content.

    python3 bench/make-page-vault.py <empty dir>
"""
import datetime, os, struct, subprocess, sys, zlib

V = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
subprocess.run([sys.executable, os.path.join(here, "..", "ci", "make-vault.py"), V], check=True)
t = datetime.date.today()
d = lambda n: (t + datetime.timedelta(days=n)).isoformat()

# A soft gradient picture for the note.
os.makedirs(V + "/attachments", exist_ok=True)
w, h = 640, 360
raw = b"".join(b"\x00" + bytes(sum(([int(80 + 100 * x / w), int(90 + 80 * y / h), 220] for x in range(w)), [])) for y in range(h))
chunk = lambda k, b: struct.pack(">I", len(b)) + k + b + struct.pack(">I", zlib.crc32(k + b) & 0xFFFFFFFF)
with open(V + "/attachments/atlas-board.png", "wb") as f:
    f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))

note = f"""---
title: Atlas Launch Plan
status: In progress
owner: "[[Ada Lovelace]]"
due: {d(9)}
tags:
  - project
  - atlas
priority: high
budget: 12000
public: false
---
# Atlas Launch Plan

The plan to ship the new onboarding for small teams. Owner [[Ada Lovelace]], reviewed with [[Grace Hopper]]. See [[#Risks]] before the review.

> [!tip] Where we are
> Beta is live for 40 teams. Pricing page is the last blocker.

## Goals

- Activation above **45%** in the first week
- Time to first note under 2 minutes
- Keep support tickets flat

## Timeline

| Phase | Owner | Date |
|---|---|---|
| Private beta | Ada | {d(-6)} |
| Pricing page | Grace | {d(2)} |
| Public launch | Ada | {d(9)} |

![[atlas-board.png]]

## Tasks

- [ ] !! Finish the pricing page [[{d(1)}]] @16:30
- [ ] Weekly sync with design @repeat(weekly) [[{d(3)}]]
- [ ] ! Draft the launch email [[{d(5)}]]
- [ ] Review analytics every morning @repeat(daily)
- [x] Ship the beta invite flow [[{d(-2)}]]

## Risks

1. Pricing may slip if legal review takes longer
2. The import from other apps is still slow on big vaults
3. Support load in the first week

## Notes from interviews

Small teams want to start from a template, not a blank page. Three of five asked for a calendar view. #research

### Quotes

> "I just want my notes where my team already is."

## Links

- https://example.com/atlas-brief
- [[Project Atlas]]
- [[Designing Data-Intensive Applications]]
"""
with open(V + "/Projects/Atlas Launch Plan.md", "w") as f:
    f.write(note)
with open(V + f"/daily/{d(0)}.md", "a") as f:
    f.write(f"\n- [ ] !! Call the printer about [[Atlas Launch Plan]] [[{d(1)}]] @09:30\n- [ ] Check [[Atlas Launch Plan]] numbers @repeat(weekly)\nLunch with [[Ada Lovelace]] to go over [[Atlas Launch Plan]] on {d(2)}.\n")
with open(V + f"/daily/{d(-1)}.md", "a") as f:
    f.write(f"- [ ] ! Send the [[Atlas Launch Plan]] deck to Grace [[{d(4)}]]\n")
with open(V + "/Knowledge/Reading list.md", "w") as f:
    f.write("# Reading list\n\n" + "".join(
        f"## Book {i}\n\nA few lines about book {i}: what it argues, what to keep, and where it fails. Worth a second read for the chapter on habits. #book\n\n- [ ] Write the summary of book {i} @repeat(monthly)\n\n"
        for i in range(1, 30)))
# An X post saved the way Kore's share sheet saves one (placed-capture.ts).
os.makedirs(V + "/assets", exist_ok=True)
for name, size, tint in [("x-avatar-ada.png", 80, (120, 90, 200)), ("x-2128-1.png", 600, (90, 150, 210))]:
    side = size
    pixels = b"".join(b"\x00" + bytes(list(tint) * side) for _ in range(side if size == 80 else 338))
    with open(V + "/assets/" + name, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", side, side if size == 80 else 338, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b""))
with open(V + f"/daily/{d(-1)}.md", "a") as f:
    f.write("\n### Links\n\n- ![|40](assets/x-avatar-ada.png) **Ada Lovelace** [@ada](https://x.com/ada) [6 Dec 2026](https://x.com/ada/status/2128000000000000001) [[X posts]]\n"
            "  > Taste, vision, agency, judgement. The rest can be learned on the job.\n  >\n  > ![](assets/x-2128-1.png)\n"
            # Its avatar never reached this device (not synced, or the download failed):
            # initials on an accent disc. The path is wrapped in <>, as for a name with spaces.
            "- ![|40](<assets/x avatar grace.png>) **Grace Hopper** [@grace](https://x.com/grace) [7 Dec 2026](https://x.com/grace/status/2129000000000000001) [[X posts]]\n"
            "  > Ship it, then make it better.\n")
with open(V + "/X posts.md", "w") as f:
    f.write("# X posts\n")
# A long bullet at the end of today, to press Return on.
with open(V + f"/daily/{d(0)}.md", "a") as f:
    f.write("- For Atlas I could change the brand, find a new name, maybe a person's name, and use my own as the first one to launch the platform from zero\n")
print("page vault ready in", V)
os.makedirs(V + "/Research", exist_ok=True)
with open(V + "/Research/Voice AI market.md", "w") as f:
    f.write("# Voice AI market\n\nPricing reference: [Stripe pricing](https://stripe.com/pricing) and the [speech page](https://en.wikipedia.org/wiki/Speech_synthesis) on usage billing.\n\n"
            "https://en.wikipedia.org/wiki/Speech_recognition\n\n![](https://www.youtube.com/watch?v=aircAruvnKk)\n\n- [0:00](https://youtu.be/aircAruvnKk?t=0) Intro\n\n"
            "Takeaway: the report <https://example.com/report> stays a plain link.\n\n![](https://x.com/jack/status/20)\n\n## Notes\n\n" + "".join(f"- Finding {i}: usage pricing beats seats for voice minutes.\n" for i in range(1, 25)))
with open(V + "/Research/Launch notes.md", "w") as f:
    f.write("# Launch notes\n\nShip the beta to early readers this week.\n\nPricing stays simple and fair for everyone.\n\n- Write the announcement\n- Record the demo\n- Tell the waitlist\n\nThe launch date moves if the beta finds a blocker.\n")
# Types for the note pickers' rows: Person with its own icon, on Ada and Grace,
# and a note four folders deep, whose crumbs fold.
os.makedirs(V + "/tags", exist_ok=True)
with open(V + "/tags/person.md", "w") as f:
    f.write("---\nkore: tag\nicon: icon:user-circle\nfolder: People\n---\n# Person\n")
for name in ["Ada Lovelace", "Grace Hopper"]:
    p = V + "/People/" + name + ".md"
    if os.path.exists(p):
        body = open(p).read()
        if not body.startswith("---"):
            with open(p, "w") as f: f.write("---\ntags: [person]\n---\n" + body)
os.makedirs(V + "/Areas/Work/Clients/Acme", exist_ok=True)
with open(V + "/Areas/Work/Clients/Acme/Acme kickoff.md", "w") as f:
    f.write("# Acme kickoff\n\nAgenda and owners.\n")
