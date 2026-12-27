#!/usr/bin/env python3
"""Media notes for the bench, shaped like Mario's real ones (2026-12-20,
"lag nella nota Links ... incoming backlinks con immagini"): a day of saved X
posts, each a byline with its avatar and eight to eleven pictures in the
quote, an "X posts" note that 150 posts link to, and a project with its days. Pictures are one JPEG
(1200 x 1500, as X serves them) copied under every name, so each is decoded
on its own as the app would. Needs macOS `sips`."""
import pathlib, random, shutil, struct, subprocess, sys, zlib

root = pathlib.Path(sys.argv[1])
assets = root / "Media" / "assets"
assets.mkdir(parents=True, exist_ok=True)

def png(path, w, h, seed):
    rnd = random.Random(seed)
    rows = b"".join(b"\0" + bytes((x * 7 + y * 3 + (x * y // 97) % 23) & 255 for x in range(w * 3)) for y in range(h))
    chunk = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + chunk(b"IDAT", zlib.compress(rows, 6)) + chunk(b"IEND", b""))

def jpeg(name, w, h, seed):
    src = assets / f"{name}.png"
    png(src, w, h, seed)
    subprocess.run(["sips", "-s", "format", "jpeg", str(src), "--out", str(assets / f"{name}.jpg")], check=True, capture_output=True)
    src.unlink()
    return assets / f"{name}.jpg"

picture = jpeg("base-picture", 1200, 1500, 1)
avatar = jpeg("base-avatar", 96, 96, 2)

def post(i, pictures, day="17 Dec 2026"):
    shutil.copy(avatar, assets / f"x-avatar-{i}.jpg")
    lines = [f"- ![|40](assets/x-avatar-{i}.jpg) **Author {i}** [@author{i}](https://x.com/author{i}) "
             f"[{day}](https://x.com/author{i}/status/{2133000000000000000 + i}?s=12) [[X posts]]", "",
             f"  > How to use idea number {i} to get ahead of most people:", "  >"]
    for k in range(1, pictures + 1):
        shutil.copy(picture, assets / f"x-{i}-{k}.jpg")
        lines += [f"  > ![](assets/x-{i}-{k}.jpg)", "  >"]
    return "\n".join(lines[:-1]) + "\n"

day = ["## [[Links]]", "- Second order thinking with saved posts", ""]
for i in range(6):
    day += [post(i, 8 if i % 2 else 11), ""]
(root / "Media" / "X day.md").write_text("\n".join(day))
(root / "Media" / "Links.md").write_text("# Links\n")
posts = root / "Media" / "Posts"
posts.mkdir(exist_ok=True)
for i in range(100, 250):
    (posts / f"Post {i}.md").write_text("Saved for later reading\n\n" + post(i, 1))
(root / "Media" / "X posts.md").write_text("Posts saved from X land here\n")

# A project with its properties, named eight times a day for sixty days: the
# page whose sections the bench folds and opens.
fields = "\n".join(f"field-{i}: Value number {i}" for i in range(1, 11))
words = "\n\n".join(f"Paragraph {i} keeps the plan for the project in plain words, long enough to wrap over a line or two of the page." for i in range(12))
(root / "Media" / "Project.md").write_text(f"---\nstatus: active\ntags: [work, plan]\n{fields}\n---\n{words}\n")
days = root / "Media" / "Days"
days.mkdir(exist_ok=True)
for i in range(60):
    said = "\n".join(f"- Step {k} of day {i} moves [[Project]] a little further on, with what was decided and why" for k in range(8))
    (days / f"Day {i}.md").write_text(said + "\n")
print(f"[seed-media] {sum(1 for _ in assets.iterdir())} pictures")
