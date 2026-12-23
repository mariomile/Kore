#!/usr/bin/env python3
"""The vault the website's screenshots are taken in: a small studio making a
trail map app. Every person, place and note is made up.

    python3 make-vault.py <vault folder>        (needs pillow and numpy)

Days are counted from today, so a shot never shows an old date.
The chat's demo engine (-KoreDemoChat) names Project Atlas, Writing well, Ada
and three open tasks: keep those here.
"""
import datetime
import os
import pathlib
import sys
import time

import numpy as np
from PIL import Image

root = pathlib.Path(sys.argv[1])
today = datetime.date.today()


def day(offset):
    return (today + datetime.timedelta(days=offset)).isoformat()


# The next Friday that is not today: "the launch moved to Friday".
friday = (4 - today.weekday()) % 7 or 7


def ramp(stops, value):
    at = np.linspace(0, 1, len(stops))
    return np.stack([np.interp(value, at, [stop[c] for stop in stops]) for c in range(3)], -1)


def noise(width, height, cells, seed):
    # Floats all the way: 8 bit heights would fray the lines.
    grid = np.random.default_rng(seed).random((cells, cells * 2)).astype("float32")
    return np.asarray(Image.fromarray(grid, "F").resize((width, height), Image.BICUBIC), float)


def contours(path, stops, seed, width=1920, height=720):
    """A topographic map: height lines over a soft tint."""
    land = noise(width, height, 5, seed) * 0.75 + noise(width, height, 10, seed + 1) * 0.25
    land = (land - land.min()) / (land.max() - land.min())
    levels = land * 22
    slope = np.hypot(*np.gradient(levels)) + 1e-6
    line = np.clip(1.6 - np.abs(levels - np.round(levels)) / slope, 0, 1)
    strong = np.where(np.round(levels) % 5 == 0, 0.62, 0.3)
    color = ramp(stops, land)
    color = color + (np.array([255, 255, 255]) - color) * (line * strong)[..., None]
    save(path, color)


def ridges(path, sky, near, far, seed, width=1600, height=1000):
    """Layers of hills under a morning sky."""
    ys = np.linspace(0, 1, height)[:, None] * np.ones((1, width))
    color = ramp(sky, ys)
    random = np.random.default_rng(seed)
    xs = np.linspace(0, 1, width)
    layers = 6
    for layer in range(layers):
        depth = layer / (layers - 1)
        edge = 0.42 + depth * 0.42
        for octave in range(1, 7):
            edge = edge + np.sin(xs * np.pi * 2 * octave * (0.8 + random.random()) + random.random() * 7) * 0.05 / octave
        mask = np.clip((ys - edge[None, :]) * height / 1.5, 0, 1)[..., None]
        tone = np.array(far) + (np.array(near) - np.array(far)) * depth
        color = color * (1 - mask) + tone * mask
    save(path, color)


def save(path, color):
    file = root / path
    file.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(np.clip(color, 0, 255).astype("uint8")).save(file, quality=92)


contours("attachments/atlas-cover.jpg", [(38, 84, 92), (74, 128, 118), (158, 178, 132), (226, 206, 158)], 11)
ridges("attachments/ridge-loop.jpg", [(247, 214, 184), (243, 230, 214), (214, 226, 230)], (34, 62, 68), (176, 196, 200), 4)
ridges("attachments/lake-morning.jpg", [(120, 142, 190), (222, 190, 196), (250, 224, 196)], (40, 44, 82), (178, 170, 200), 9)

PROJECT_TYPE = """---
kore: tag
icon: icon:rocket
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
  - key: started
    name: Started
    type: date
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
    start: started
    end: due
    zoom: month
---
# Project
"""
PERSON_TYPE = """---
kore: tag
icon: icon:user
folder: People
properties:
  - key: role
    name: Role
    type: text
---
# Person
"""
BOOK_TYPE = """---
kore: tag
icon: icon:book
folder: Library
properties:
  - key: author
    name: Author
    type: text
  - key: status
    name: Status
    type: status
    options: [To read, Reading, Finished]
---
# Book
"""

# (hours since the last edit, path, text). The order is the one All notes shows.
notes = [
    (0.2, f"daily/{day(0)}.md", f"""## Morning
Coffee with [[Ada Lindqvist]] about [[Project Atlas]]. She walked the Ridge loop with no signal for two hours and never noticed, which is the best review the offline maps could get.

- [ ] Send the Atlas brief to the team
- [ ] Go through [[Project Atlas]] with Ada
- [ ] Book the dentist
- [x] Review the budget

## Notes
The launch moved to Friday. One more day to test downloads on older phones.

People look for the download button on the map, not in settings. Added to [[Offline first]].

## Evening
Finish the chapter on contrast in [[Quiet Type]].
"""),
    (0.6, "Projects/Project Atlas.md", f"""---
pinned: 1
tags: [project]
cover: attachments/atlas-cover.jpg
status: Active
priority: High
owner: "[[Ada Lindqvist]]"
due: {day(friday)}
shipped: false
started: {day(-34)}
---
# Project Atlas

Trail maps that keep working when the signal doesn't. Built on [[Offline first]], tested on the [[Ridge loop field test]].

## Next
- [ ] Write the pricing page [[{day(1)}]]
- [ ] Record the ten second demo [[{day(2)}]]
- [x] Offline downloads on the map
"""),
    (1.4, "Knowledge/Offline first.md", """---
pinned: 2
---
# Offline first

The app should never ask whether you are online. It opens, it draws, it saves, and it catches up later.

Three rules we keep coming back to:

- Read from the disk, always. The network only refreshes it.
- Every edit lands here first, then travels.
- When two edits meet, keep both and say so.

It started as a note for [[Project Atlas]] and now shapes everything we make. [[Noor Haddad]] wrote the sync, and the [[Ridge loop field test]] showed what was missing: people download a map where they see it.

See also [[Writing well]]: an error message is writing too.
"""),
    (3, "Projects/Ridge loop field test.md", f"""---
tags: [project]
status: Done
priority: High
owner: "[[June Okafor]]"
due: {day(-4)}
shipped: true
started: {day(-13)}
---
# Ridge loop field test

![](attachments/ridge-loop.jpg)

Six people, eleven kilometres, one dead zone. Everyone found the way back with [[Offline first]] maps.

- Two looked for downloads in settings
- Four tapped the map
"""),
    (6, "People/Ada Lindqvist.md", """---
tags: [person]
role: Design lead
---
# Ada Lindqvist

Leads design on [[Project Atlas]]. Thinks in maps, prefers walks to meetings.
"""),
    (9, "Knowledge/Writing well.md", """# Writing well

Short sentences. One idea per paragraph. Cut every word that does no work.

Read it aloud. Where you run out of breath, the reader does too.
"""),
    (22, "Library/Quiet Type.md", """---
tags: [book]
author: Marta Velling
status: Reading
---
# Quiet Type

Good typography is the kind you stop seeing after the first line.
"""),
    (25, "Inbox/Weekend by the lake.md", """# Weekend by the lake

![](attachments/lake-morning.jpg)

- Early train on Saturday, bikes on board
- Bakery by the station opens at seven
- Bring the good thermos
"""),
    (28, f"daily/{day(-1)}.md", """## Morning
Budget review with [[Tomás Reyes]]. We can afford one more month of testing.

- [x] Reply to the print shop
- [x] Pick the icon for [[Project Atlas]]

## Notes
[[June Okafor]] sent the numbers from the [[Ridge loop field test]]. Written up in [[Offline first]].
"""),
    (31, "Projects/Winter guide.md", f"""---
tags: [project]
status: Active
priority: Medium
owner: "[[June Okafor]]"
due: {day(12)}
shipped: false
started: {day(-9)}
---
# Winter guide

Twelve snow walks you can do without a car. Text by June, maps from [[Project Atlas]].
"""),
    (47, "Projects/Sync engine.md", f"""---
tags: [project]
status: Active
priority: High
owner: "[[Noor Haddad]]"
due: {day(9)}
shipped: false
started: {day(-26)}
---
# Sync engine

Keeps two phones and a laptop in step. The rules live in [[Offline first]].
"""),
    (50, "Knowledge/Pricing notes.md", """# Pricing notes

One price, paid once a year. No tiers to compare at the trailhead.

Ask [[Tomás Reyes]] what the break-even is with 2,000 walkers.
"""),
    (54, f"daily/{day(-2)}.md", """- [x] Book the van for the field test
- [x] Print six paper maps, just in case

Long call with [[Noor Haddad]] about conflicts. When two edits meet we keep both.
"""),
    (71, "Projects/Studio website.md", f"""---
tags: [project]
status: Planning
priority: Medium
owner: "[[Ada Lindqvist]]"
due: {day(27)}
shipped: false
started: {day(4)}
---
# Studio website

One page, three pictures, a way to write to us.
"""),
    (75, "People/Noor Haddad.md", """---
tags: [person]
role: Engineering
---
# Noor Haddad

Wrote the [[Sync engine]]. Best reached before lunch.
"""),
    (77, "People/June Okafor.md", """---
tags: [person]
role: Field research
---
# June Okafor

Runs every field test. Knows which huts serve soup in January.
"""),
    (79, "People/Tomás Reyes.md", """---
tags: [person]
role: Operations
---
# Tomás Reyes

Budget, suppliers, and the only one who reads the contracts.
"""),
    (98, "Projects/Trail audio.md", f"""---
tags: [project]
status: Planning
priority: Low
owner: "[[June Okafor]]"
due: {day(48)}
shipped: false
started: {day(18)}
---
# Trail audio

Two minute stories at the viewpoints, recorded by the people who live there.
"""),
    (102, "Inbox/Lentil soup for six.md", """# Lentil soup for six

Onion, carrot, celery, slowly. Lentils, a bay leaf, forty minutes. Lemon at the end.
"""),
    (120, "Library/The Long Way Up.md", """---
tags: [book]
author: Ines Carrow
status: Finished
---
# The Long Way Up

A walk across a mountain range, one village at a time.
"""),
    (125, "Library/Small Tools.md", """---
tags: [book]
author: Per Aldous
status: To read
---
# Small Tools

Recommended by [[Tomás Reyes]].
"""),
    (150, "Projects/Paper map.md", f"""---
tags: [project]
status: Done
priority: Medium
owner: "[[Tomás Reyes]]"
due: {day(-19)}
shipped: true
started: {day(-52)}
---
# Paper map

The first thing we sold. Still the best backup battery.
"""),
    (170, "Projects/Hut directory.md", f"""---
tags: [project]
status: Planning
priority: Low
owner: "[[Noor Haddad]]"
due: {day(62)}
shipped: false
started: {day(25)}
---
# Hut directory

Opening days, beds and soup, kept current by the people who run the huts.
"""),
    (58, "Projects/Offline map tiles.md", f"""---
tags: [project]
status: Active
priority: High
owner: "[[Noor Haddad]]"
due: {day(5)}
shipped: false
started: {day(-15)}
---
# Offline map tiles

A whole valley in forty megabytes, ready before the signal goes.
"""),
    (82, "Projects/Trail signs, photographed.md", f"""---
tags: [project]
status: Done
priority: Low
owner: "[[June Okafor]]"
due: {day(-11)}
shipped: true
started: {day(-30)}
---
# Trail signs, photographed

Every signpost on the ridge loop, so a walker can check they are on the right path.
"""),
    (110, "Projects/Spring tester weekend.md", f"""---
tags: [project]
status: Planning
priority: Medium
owner: "[[Ada Lindqvist]]"
due: {day(19)}
shipped: false
started: {day(2)}
---
# Spring tester weekend

Twelve people, two huts, one long table. Ask what they did when the phone died.
"""),
    (400, "tags/project.md", PROJECT_TYPE),
    (400, "tags/person.md", PERSON_TYPE),
    (400, "tags/book.md", BOOK_TYPE),
]
now = time.time()
for hours, path, text in notes:
    file = root / path
    file.parent.mkdir(parents=True, exist_ok=True)
    file.write_text(text, encoding="utf-8")
    os.utime(file, (now - hours * 3600,) * 2)
print(f"{len(notes)} notes in {root}")
