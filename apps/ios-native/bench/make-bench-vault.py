#!/usr/bin/env python3
"""The synthetic 5,000-note vault perf-vs-tauri.md measures both apps on.
Deterministic (seeded), no personal content: 4,600 notes in 12 folders with
links, tags, frontmatter and tasks, 365 daily notes, 30 type definitions and
5 long notes (the longest ~300 KB) for note open, typing and scroll.

    python3 bench/make-bench-vault.py <empty dir>
"""
import datetime, os, random, sys

V = sys.argv[1]
rng = random.Random(5000)
WORDS = ("note idea project review plan draft meeting design build ship launch metric user agent sync vault link "
         "graph search folder type task daily focus write read learn system memory cloud editor quiet fast native "
         "swift layout scroll frame budget measure keep trust simple layer clear honest").split()
FOLDERS = ["Projects", "Areas", "Resources", "Archive", "People", "Companies", "Meetings", "Ideas",
           "Reading", "Journal/Weekly", "Knowledge/Product", "Knowledge/Engineering"]
TYPES = ["Person", "Company", "Meeting", "Book", "Project", "Idea", "Article", "Recipe", "Place", "Tool"] + \
        [f"Kind {n}" for n in range(1, 21)]


def write(path, text):
    full = os.path.join(V, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    with open(full, "w") as f:
        f.write(text)


def sentence(n=12):
    s = " ".join(rng.choice(WORDS) for _ in range(n))
    return s[0].upper() + s[1:] + "."


titles = [f"{rng.choice(WORDS).title()} {rng.choice(WORDS)} {n}" for n in range(4600)]

for n, title in enumerate(titles):
    folder = FOLDERS[n % len(FOLDERS)]
    kind = TYPES[n % len(TYPES)].lower() if n % 3 == 0 else None
    front = f"---\ntype: {kind}\nstatus: {rng.choice(['active', 'done', 'reading'])}\n---\n" if kind else ""
    links = " ".join(f"[[{rng.choice(titles)}]]" for _ in range(rng.randint(0, 4)))
    tags = " ".join(f"#{rng.choice(WORDS)}" for _ in range(rng.randint(0, 3)))
    body = "\n\n".join(sentence(rng.randint(8, 30)) for _ in range(rng.randint(1, 12)))
    tasks = "\n".join(f"- [{rng.choice([' ', 'x'])}] {sentence(5)}" for _ in range(rng.randint(0, 3)))
    write(f"{folder}/{title}.md", f"{front}# {title}\n\n{body}\n\n{links} {tags}\n\n{tasks}\n")

start = datetime.date(2026, 1, 1)
for d in range(365):
    day = (start + datetime.timedelta(days=d)).isoformat()
    write(f"daily/{day}.md", f"- {sentence(10)}\n- [ ] {sentence(6)}\n- [[{rng.choice(titles)}]]\n")

for t in TYPES:
    write(f"tags/{t}.md", f"---\nkore: tag\n---\n# {t}\n")

for n, kb in enumerate([20, 60, 120, 200, 300]):
    lines = [f"# Long note {kb} KB", ""]
    while sum(len(l) + 1 for l in lines) < kb * 1024:
        lines.append(f"## {sentence(4)}" if len(lines) % 40 == 0 else
                     f"- [ ] {sentence(8)}" if len(lines) % 7 == 0 else sentence(rng.randint(10, 40)))
        lines.append("")
    write(f"Long/Long note {kb} KB.md", "\n".join(lines))

rows = [f"| {sentence(2)} {n} | {sentence(rng.randint(8, 24))} | [[{rng.choice(titles)}]] |" for n in range(600)]
write("Long/Long table.md", "\n".join(["# Long table", "", "| Name | Use it when | Seen in |", "|---|---|---|", *rows, "", "The end", ""]))

print(f"{V}: 4600 notes, 365 daily, {len(TYPES)} types, 5 long notes, a table of 600 rows")
