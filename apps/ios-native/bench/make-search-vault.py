#!/usr/bin/env python3
"""The synthetic vault KoreNativeUITests/SearchTests uses: bench/make-page-vault.py
plus a project folder with a folder note, notes that carry tags, properties and
phrases the operators filter on, a pinned note, an old note, a daily line that
links the project, and an index built with bench/make-search-index.py.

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


write("Projects/Kore/Kore.md", f"---\nstatus: active\n---\n# Kore\n\nThe notes app. #product\n\n- [ ] Draft the Kore brief\n- [ ] Pick the launch date [[{d(3)}]] @09:30\n")
write("Projects/Kore/Roadmap.md", "---\nstatus: reading\ntags:\n  - work/deep\n---\n# Roadmap\n\nThe plan for the next quarter. #planning\n\n- [ ] Review the roadmap with Ada\n")
write("Knowledge/Deep work.md", "---\nstatus: reading\nrating: 5\n---\n# Deep work\n\nFocus without distraction. #work/deep #reading\n")
write("Knowledge/Draft ideas.md", "# Draft ideas\n\nRough thoughts about the next quarter. #work #draft\n")
write("Knowledge/Old idea.md", "# Old idea\n\nA thought from last month. #work\n", age_days=40)
write("Pinned thing.md", "---\npinned: true\n---\n# Pinned thing\n\nAlways on top. #reading\n")

with open(os.path.join(V, f"daily/{today.isoformat()}.md"), "a") as f:
    f.write("\n- [ ] Call Ada about [[Kore]]\n")

subprocess.run([sys.executable, os.path.join(here, "make-search-index.py"), V], check=True)
