import os, sys
v = sys.argv[1]
os.makedirs(v + "/Projects", exist_ok=True)
os.makedirs(v + "/daily", exist_ok=True)
L = ["---", "type: Project", "tags:", "  - domain/places", "status: active", "role: personal",
     "description: Find a two-room flat to rent long term in the city, within budget, in one of the preferred areas, tracked by the agent",
     "project: Flat Hunt", "owner: Alex", "area: Housing", "priority: high", "start: 2026-10-18",
     "last_updated: 2026-12-01", "budget: 1200", "rooms: 2", "---",
     "# Flat Hunt", "",
     "*Find a two-room flat to rent long term, within budget, in one of the preferred areas. Tracked by the agent; list of projects in [[Projects]].*", ""]
sections = ["Brief", "Context from the vault", "Open questions", "Liked", "Rejected", "Next steps"]
n = 0
for s in sections:
    L.append("## " + s); L.append("")
    for i in range(8):
        n += 1
        L.append(f"- Item {n}: budget up to about 1,200 a month with shared costs included, in every area (from [[2026-10-18]] evening; first ideal 1,000 or less, cap 1,100 with costs). [source: Alex; since: 2026-10-18] [until: [[2026-12-01]], see row below] see [[Area Notes]]")
        if i == 2:
            for k in range(1, 6):
                L.append(f"\t{k}. Area {k}, near the station and the park, with good transport links all day")
        if i == 5:
            L.append("\t- Nested: ground floor excluded, lift unspecified (from [[2026-10-18]])")
            L.append("\t\t- Deeper nested item with a [[Wiki Link]] and some more words to wrap")
    if s == "Liked":
        L.append(""); L.append("- https://example.com/listing/two-room-flat"); 
    L.append("")
    L.append("### Notes"); L.append("")
    L.append("Paragraph of plain prose that runs long enough to wrap over several lines on an iPhone screen, so the layout has real paragraphs between the lists, as in a real project note written by an agent over weeks.")
    L.append("")
open(v + "/Projects/Flat Hunt.md", "w").write("\n".join(L) + "\n")
open(v + "/Area Notes.md", "w").write("# Area Notes\n\nSome notes.\n")
open(v + "/Projects.md", "w").write("# Projects\n")
print(len(L), "lines")
