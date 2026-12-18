"""The vault the TextKit 1 engine is measured on (bench/tk1-bench.sh): one
note of exactly 5,000 lines in the shapes the editor draws today (headings,
bullets nested three deep, tasks open and done, numbered items, paragraphs
that wrap, inline bold, code and wiki links, blank lines), plus a small one.
Deterministic: the same bytes every run."""
import os, random, sys

v = sys.argv[1]
os.makedirs(v + "/Long", exist_ok=True)
rng = random.Random(1717)
words = ("note vault layout caret glyph paragraph heading budget quiet trust graph swift "
         "design metric engine scroll frame bullet task link editor marker hidden line").split()

def sentence(n):
    out = []
    for i in range(n):
        w = rng.choice(words)
        r = rng.random()
        if r < 0.04: w = f"**{w}**"
        elif r < 0.07: w = f"`{w}`"
        elif r < 0.10: w = f"[[{w.capitalize()} {rng.choice(words)}]]"
        out.append(w)
    return " ".join(out).capitalize()

lines = ["# Five thousand lines", ""]
while len(lines) < 5000:
    k = len(lines) % 50
    if k == 0:
        lines += [f"## {sentence(4)}", ""]
    elif k == 25:
        lines += [f"### {sentence(3)}", ""]
    elif k in (5, 6, 7):
        lines.append(f"- {sentence(rng.randint(4, 14))}")
    elif k == 8:
        lines.append(f"\t- {sentence(rng.randint(4, 10))}")
    elif k == 9:
        lines.append(f"\t\t- {sentence(rng.randint(4, 10))}")
    elif k in (12, 13, 14):
        lines.append(f"- [{'x' if rng.random() < 0.3 else ' '}] {sentence(rng.randint(4, 12))}")
    elif k in (17, 18):
        lines.append(f"{k - 16}. {sentence(rng.randint(4, 12))}")
    elif k in (10, 15, 19, 30, 40):
        lines.append("")
    else:
        lines.append(sentence(rng.randint(8, 40)))
lines = lines[:5000]
open(v + "/Long/Five thousand lines.md", "w").write("\n".join(lines) + "\n")
open(v + "/Small.md", "w").write("# Small\n\n- one\n- [ ] two\n\nwords\n")
