#!/usr/bin/env python3
"""The synthetic vault KoreNativeUITests/SearchTests uses: bench/make-page-vault.py
plus a project folder with a folder note, notes that carry tags, properties and
phrases the operators filter on, a pinned note, an old note and a daily line
that links the project.

    python3 bench/make-search-vault.py <empty dir>
"""
import datetime, os, subprocess, sys, time

V = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
subprocess.run([sys.executable, os.path.join(here, "make-page-vault.py"), V], check=True, stdout=subprocess.DEVNULL)
today = datetime.date.today()
d = lambda n: (today + datetime.timedelta(days=n)).isoformat()


def write(path, text, age_days=0):
    full = os.path.join(V, path)
    os.makedirs(os.path.dirname(full), exist_ok=True)
    open(full, "w").write(text)
    if age_days:
        stamp = time.time() - age_days * 86400
        os.utime(full, (stamp, stamp))


write("Projects/Kore/Kore.md", f"---\nstatus: active\n---\n# Kore\n\nThe notes app. #product\n\n- [ ] Draft the Kore brief [[{d(5)}]]\n- [ ] Pick the launch date [[{d(3)}]] @09:30\n")
write("Projects/Kore/Roadmap.md", f"---\nstatus: reading\ntags:\n  - work/deep\n---\n# Roadmap\n\nThe plan for the next quarter. #planning\n\n- [ ] Review the roadmap with Ada [[{d(4)}]]\n")
write("Projects/Garden.md", f"# Garden\n\nRaised beds by the south wall.\n\n- [ ] Order the soil [[{d(6)}]]\n")
write("Knowledge/Deep work.md", "---\nstatus: reading\nrating: 5\ntags:\n  - work/deep\n  - reading\n---\n# Deep work\n\nFocus without distraction.\n")
write("Knowledge/Draft ideas.md", "---\ntags:\n  - work\n  - draft\n---\n# Draft ideas\n\nRough thoughts about the next quarter.\n")
write("Knowledge/Old idea.md", "---\ntags:\n  - work\n---\n# Old idea\n\nA thought from last month.\n", age_days=40)
write("Pinned thing.md", "---\npinned: true\n---\n# Pinned thing\n\nAlways on top. #reading\n")

with open(os.path.join(V, f"daily/{today.isoformat()}.md"), "a") as f:
    f.write("\n- [ ] Call Ada about [[Kore]]\n")
