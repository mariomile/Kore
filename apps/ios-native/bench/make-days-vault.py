#!/usr/bin/env python3
"""A Daily worth swiping through: each of the last 8 days holds 3 saved X
posts (two dozen quoted headings, a picture) and 25 tasks with dates. The
speed gate swipes, scrolls and types in it (scripts/perf-gate.sh). Synthetic
content only. Usage: make-days-vault.py <root>"""
import datetime, os, sys
from PIL import Image

root = sys.argv[1]
today = datetime.date.today()
for folder in ("daily", "assets", "notes"):
    os.makedirs(f"{root}/{folder}", exist_ok=True)
Image.new("RGB", (200, 200), (214, 160, 120)).save(f"{root}/assets/avatar.png")
for n, size in enumerate([(1200, 1400), (1600, 900), (1080, 1080)]):
    Image.linear_gradient("L").resize(size).convert("RGB").save(f"{root}/assets/post-{n}.png")


def write(path, text):
    with open(f"{root}/{path}", "w") as file:
        file.write(text)


def post(n):
    lines = [f"- ![|40](assets/avatar.png) **Ada Lovelace** [@ada](https://x.com/ada) [8 Dec 2026](https://x.com/ada/status/{n}) [[X posts]]", ""]
    for phase in range(1, 9):
        lines += ["  > Agents read the codebase before they edit it. A short record of what they found keeps the next run grounded in facts.",
                  f"  > ### Phase {phase} (Audit)", "  > - Read `AGENTS.md` first", "  >"]
    return lines + [f"  > ![](assets/post-{n}.png)", ""]


write("notes/X posts.md", "# X posts\n")
for back in range(-2, 9):
    day = today - datetime.timedelta(days=back)
    lines = [line for n in range(3) for line in post(n)]
    lines += ["The plan for the week, in a few plain words", ""]
    lines += [f"- [{'x' if n % 3 else ' '}] Task {n} for the week [[{day + datetime.timedelta(days=n % 5)}]] #work" for n in range(25)]
    write(f"daily/{day}.md", "\n".join(lines) + "\n" if back >= 0 else "- A short day\n")
