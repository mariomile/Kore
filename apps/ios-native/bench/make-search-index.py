#!/usr/bin/env python3
"""A `.kore/index.sqlite` for a synthetic vault, so the search operators run
the index's SQL (tags, note_properties, backlinks, FTS5) in the simulator the
way they do on a vault the Mac indexed. Applies the real migrations of
crates/index-schema (minus the ones that need the sqlite-vec extension) and
fills notes, tags, note_properties, links, note_claims, tasks and search_fts from
the Markdown files. A stand-in for Kore's indexer, only as faithful as the
operators need; not for real vaults.

    python3 bench/make-search-index.py <vault dir>
"""
import glob, os, re, sqlite3, sys

root = sys.argv[1]
here = os.path.dirname(os.path.abspath(__file__))
os.makedirs(root + "/.kore", exist_ok=True)
dbp = root + "/.kore/index.sqlite"
if os.path.exists(dbp):
    os.remove(dbp)
db = sqlite3.connect(dbp)
for f in sorted(glob.glob(os.path.join(here, "..", "..", "..", "crates", "index-schema", "migrations", "*.sql"))):
    if os.path.basename(f).startswith(("0002", "0003", "0029")):
        continue
    db.executescript(open(f).read())

DAY = re.compile(r"^\d{4}-\d{2}-\d{2}$")
TAG = re.compile(r"(?:^|\s)#([^\W\d_][\w/-]*)", re.UNICODE)
TASK = re.compile(r"^[ \t]*(?:[-*+]|\d+[.)])[ \t]+(\[([ xX])\])[ \t]*(.*)$", re.M)
LINK = re.compile(r"\[\[([^\]|#\n]+)(?:#[^\]|]*)?(?:\|([^\]]*))?\]\]")


def frontmatter(text):
    """(properties, body): flat `key: value` and `key:` + `- item` lists."""
    if not text.startswith("---\n"):
        return {}, text
    end = text.find("\n---", 4)
    if end < 0:
        return {}, text
    props, key = {}, None
    for line in text[4:end].split("\n"):
        item = re.match(r"^\s+-\s+(.*)$", line)
        if item and key:
            props[key].append(item.group(1).strip().strip('"'))
            continue
        pair = re.match(r"^([A-Za-z0-9_-]+):\s*(.*)$", line)
        if pair:
            key = pair.group(1)
            value = pair.group(2).strip().strip('"')
            props[key] = [] if value == "" else value
    return props, text[end + 4:].lstrip("\n")


paths = []
for dirpath, dirs, files in os.walk(root):
    dirs[:] = [d for d in dirs if not d.startswith(".")]
    for name in files:
        if name.endswith(".md"):
            paths.append(os.path.relpath(os.path.join(dirpath, name), root))

for path in sorted(paths):
    text = open(os.path.join(root, path)).read()
    props, body = frontmatter(text)
    stem = os.path.splitext(os.path.basename(path))[0]
    heading = re.search(r"^#\s+(.+)$", body, re.M)
    title = heading.group(1).strip() if heading else stem
    daily = stem if DAY.match(stem) and path.startswith("daily/") else None
    mtime = int(os.path.getmtime(os.path.join(root, path)) * 1000)
    preview = next((l.strip() for l in body.split("\n") if l.strip() and not l.startswith("#")), "")[:140]
    pinned = 1 if str(props.get("pinned", "")).lower() == "true" else 0
    db.execute(
        "insert into notes(path, title, title_key, daily_date, file_hash, mtime, updated_at, is_pinned, preview, kind, path_key) values(?,?,?,?,?,?,?,?,?,?,?)",
        (path, title, title.lower(), daily, "x", mtime, mtime, pinned, preview, "daily" if daily else "note", path.lower()),
    )
    tags = set(TAG.findall(body))
    for t in props.get("tags", []) if isinstance(props.get("tags"), list) else []:
        tags.add(t.lstrip("#"))
    for t in sorted(tags):
        db.execute("insert into tags(note_path, tag, tag_key) values(?,?,?)", (path, t, t.lower()))
    for k, v in props.items():
        if k == "tags":
            continue
        if isinstance(v, list):
            db.execute("insert into note_properties values(?,?,?,?,?)", (path, k, '["' + '","'.join(v) + '"]', "list", None))
        else:
            kind = "boolean" if v.lower() in ("true", "false") else "number" if re.match(r"^-?\d+(\.\d+)?$", v) else "string"
            db.execute("insert into note_properties values(?,?,?,?,?)", (path, k, v, kind, float(v) if kind == "number" else None))
    for m in LINK.finditer(body):
        db.execute(
            "insert into links(source_path, kind, target_raw, target_key, alias, pos_from, pos_to) values(?,?,?,?,?,?,?)",
            (path, "wiki", m.group(1).strip(), m.group(1).strip().lower(), m.group(2), m.start(), m.end()),
        )
    claims = {(stem.lower(), 4), (title.lower(), 2)}
    if daily:
        claims.add((daily, 1))
    for key, tier in claims:
        db.execute("insert or ignore into note_claims values(?,?,?)", (path, key, tier))
    db.execute("insert into search_fts(path, title, body) values(?,?,?)", (path, title, body))
    # Tasks: the marker's UTF-16 offset in the file and the line from `[` on.
    start = len(text) - len(body)
    for m in TASK.finditer(text, start):
        offset = len(text[: m.start(1)].encode("utf-16-le")) // 2
        raw = text[m.start(1) : m.end()]
        db.execute(
            "insert into tasks(note_path, marker_offset, text, raw, checked) values(?,?,?,?,?)",
            (path, offset, m.group(3).strip(), raw, 1 if m.group(2) in "xX" else 0),
        )

db.commit()
print(len(paths), "notes indexed")
