import sys, os, sqlite3
root = sys.argv[1]
def edit(path, append="", pin=False):
    p = os.path.join(root, path)
    t = open(p).read()
    if pin: t = "---\npinned: true\n---\n" + t
    if append: t = t.rstrip("\n") + "\n\n" + append + "\n"
    open(p, "w").write(t)
plan = {
 "Projects/Design principles.md": ("See [[Kore iPhone launch]] for where these apply.\n\n#design #product", True, ["design","product"]),
 "Projects/Kore iPhone launch.md": ("#product #ios", True, ["product","ios"]),
 "Projects/Roadmap Q1.md": ("#product #planning", False, ["product","planning"]),
 "Projects/Sync and iCloud.md": ("Part of [[Kore iPhone launch]].\n\n#ios", False, ["ios"]),
 "Reading/Shape Up.md": ("Used to shape [[Roadmap Q1]].\n\n#reading #product", False, ["reading","product"]),
 "Reading/Make Time.md": ("#reading", False, ["reading"]),
 "Reading/The Design of Everyday Things.md": ("The thinking behind our [[Design principles]].\n\n#reading #design", False, ["reading","design"]),
}
for path,(app,pin,_) in plan.items(): edit(path, app, pin)
dbp = os.path.join(root, ".kore/index.sqlite")
if os.path.exists(dbp) and len(sys.argv) > 2:
    db = sqlite3.connect(dbp)
    for path,(app,pin,tags) in plan.items():
        if pin: db.execute("update notes set is_pinned=1 where path=?", (path,))
        for t in tags: db.execute("insert into tags(note_path, tag, tag_key) values(?,?,?)", (path, t, t.lower()))
        text = open(os.path.join(root, path)).read()
        db.execute("delete from links where source_path=?", (path,))
        import re
        for m in re.finditer(r"\[\[([^\]|#]+)(?:[#|][^\]]*)?\]\]", text):
            db.execute("insert into links(source_path, kind, target_raw, target_key, pos_from, pos_to) values(?,?,?,?,?,?)", (path, "wiki", m.group(1), m.group(1).lower(), m.start(), m.end()))
    db.commit()
    print("index updated", db.execute("select count(*) from tags").fetchone(), db.execute("select count(*) from links").fetchone())
