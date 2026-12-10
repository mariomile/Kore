# Two long notes for the keystroke benchmark: "Long 23k" (~23 KB, the note the
# earlier runs used) and "Long 200k" (~200 KB), both real-looking project notes:
# frontmatter, headings, lists with links and tasks, nested items, prose.
import os, sys
v = sys.argv[1]
os.makedirs(v + "/Bench", exist_ok=True)

def section(n):
    L = [f"## Section {n}", ""]
    for i in range(6):
        L.append(f"- Item {n}.{i}: budget up to about 1,200 a month with shared costs included, see [[Area Notes]] and **the shortlist** from [[2026-10-18]].")
        if i == 2:
            L.append(f"\t- [ ] Call the agent about listing {n}.{i} #flat")
            L.append(f"\t- [x] Visit listing {n}.{i}, ground floor excluded")
    L += ["", "Paragraph of plain prose that runs long enough to wrap over several lines on an iPhone screen, with *some emphasis*, `inline code` and a link to https://example.com/listing so the styler has real work on every line.", ""]
    return L

for name, size in [("Long 23k", 23_000), ("Long 200k", 200_000)]:
    L = ["---", "type: Project", "status: active", "tags: [project]", "---", f"# {name}", ""]
    n = 0
    while len("\n".join(L)) < size:
        n += 1
        L += section(n)
    open(f"{v}/Bench/{name}.md", "w").write("\n".join(L) + "\n")
print("typing vault ready in", v)
