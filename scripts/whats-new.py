#!/usr/bin/env python3
"""The pictures of What's new, for Kore on the Mac and on the iPhone.

A highlight in an app's CHANGELOG.md, `- **[Icon] Title:** one line`, gets a
page of its own when the app folder holds its picture, light and dark:

    WhatsNew/<version>/<title as a slug>-light.jpg
    WhatsNew/<version>/<title as a slug>-dark.jpg

Without one it is told on the last page, with every other change.

    whats-new.py stage <mac|iphone> <light|dark> <screenshot> <x,y,width,height> <version> <title>
        Cuts the feature out of a screenshot of the real app (pixels of the
        screenshot) and puts it on the stage, so no window corner comes along.
    whats-new.py check <mac|iphone>
        Every picture belongs to a highlight, has its twin, the stage's size
        and the stage around it. Needs Pillow, as `stage` does.
    whats-new.py feed <version> <url of the WhatsNew folder> [url of the version's own picture]
        The Mac's sections for the update feed, from that version back, each
        picture's address under its highlight (App/Updates.swift reads them).
"""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

APPS = {
    # The stage in points, and the screen's pixels per point.
    # `title` and `text`: the letters that fit a page's one line and three.
    "mac": {"home": ROOT / "apps/macos-native", "stage": (496, 296), "scale": 2, "title": 44, "text": 170},
    "iphone": {"home": ROOT / "apps/ios-native", "stage": (358, 376), "scale": 3, "title": 32, "text": 120},
}
STAGE = {"light": (0xE8, 0xE8, 0xEB), "dark": (0x27, 0x27, 0x2D)}
SCHEMES = tuple(STAGE)

# How far back the feed goes: the versions a Mac may have skipped.
FEED_SECTIONS = 20

HIGHLIGHT = re.compile(r"^[*-] \*\*(?:\[([A-Za-z0-9-]+)\]\s*|(?![a-z]))([^*]+?):\*\*\s*(.+)$")


def slug(title):
    """`ReleaseTour.slug` in Swift, letter for letter."""
    return "-".join(part for part in re.split(r"[^a-z0-9]+", title.lower()) if part)


def sections(changelog):
    """(version, lines) of every release, newest first."""
    found = []
    for line in changelog.splitlines():
        heading = re.match(r"^## (\d+\.\d+\.\d+)\b", line)
        if heading:
            found.append((heading[1], [line]))
        elif found:
            found[-1][1].append(line)
    return found


def highlights(lines):
    return {slug(match[2]): match for match in map(HIGHLIGHT.match, lines) if match}


def feed(home, newest, base, hero=""):
    told = sections((home / "CHANGELOG.md").read_text())
    start = next((at for at, (version, _) in enumerate(told) if version == newest), None)
    if start is None:
        raise SystemExit(f"error: {home}/CHANGELOG.md has no {newest} section")
    out = []
    for version, lines in told[start : start + FEED_SECTIONS]:
        folder = home / "WhatsNew" / version
        for line in lines:
            out.append(line)
            match = HIGHLIGHT.match(line)
            names = [f"{slug(match[2])}-{scheme}.jpg" for scheme in SCHEMES] if match else []
            if names and all((folder / name).is_file() for name in names):
                out.append(" ".join(f"![{scheme}]({base}/{version}/{name})" for scheme, name in zip(SCHEMES, names)))
        while out and not out[-1]:
            out.pop()
        # In the newest section, the only one the apps before the carousel read.
        if hero and version == newest:
            out += ["", f"![]({hero})"]
        out.append("")
    return "\n".join(out).rstrip() + "\n"


def faults(app):
    from PIL import Image

    home, (width, height), scale = app["home"], app["stage"], app["scale"]
    told = {version: highlights(lines) for version, lines in sections((home / "CHANGELOG.md").read_text())}
    found = []
    for version, lines in sections((home / "CHANGELOG.md").read_text()):
        names = [slug(match[2]) for match in map(HIGHLIGHT.match, lines) if match]
        found += [f"{version}: two highlights are called {name}" for name in sorted(set(names)) if names.count(name) > 1]
    for folder in sorted(path for path in (home / "WhatsNew").glob("*") if path.is_dir()):
        known = told.get(folder.name, {})
        for file in sorted(folder.iterdir()):
            where = f"{folder.name}/{file.name}"
            name = re.fullmatch(r"(.+)-(light|dark)\.jpg", file.name)
            if not name or name[1] not in known:
                found.append(f"{where}: no highlight of {folder.name} has this name")
                continue
            title, scheme = name.groups()
            for part, words in (("title", known[title][2]), ("text", known[title][3])):
                if len(words) > app[part]:
                    found.append(f"{where}: its {part} is longer than {app[part]} letters")
            twin = f"{title}-{'dark' if scheme == 'light' else 'light'}.jpg"
            if not (folder / twin).is_file():
                found.append(f"{where}: {twin} is missing")
            with Image.open(file) as picture:
                if picture.size != (width * scale, height * scale):
                    found.append(f"{where}: {picture.size[0]} x {picture.size[1]}, not {width * scale} x {height * scale}")
                corner = picture.convert("RGB").getpixel((4, 4))
            if max(abs(a - b) for a, b in zip(corner, STAGE[scheme])) > 6:
                found.append(f"{where}: its corner is not the {scheme} stage; make it with `whats-new.py stage`")
    return found


def stage(app, scheme, shot, box, version, title):
    from PIL import Image, ImageDraw, ImageFilter

    scale = app["scale"]
    size = tuple(side * scale for side in app["stage"])
    margin, radius = 28 * scale, 14 * scale
    left, top, width, height = box
    with Image.open(shot) as whole:
        if left < 0 or top < 0 or left + width > whole.width or top + height > whole.height:
            raise SystemExit(f"error: {shot} is {whole.width} x {whole.height}: the cut goes past it")
        cut = whole.convert("RGB").crop((left, top, left + width, top + height))
    fit = min(1, (size[0] - 2 * margin) / width, (size[1] - 2 * margin) / height)
    # Outside a window's round corner its screenshot is black: cut further in.
    inside = round(radius * 0.3 / fit) + 2
    corners = [(x, y) for x in (inside, width - 1 - inside) for y in (inside, height - 1 - inside)]
    if scheme == "light" and any(max(cut.getpixel(corner)) < 40 for corner in corners):
        raise SystemExit(f"error: {shot}: a corner of the cut is black, as beside a window's round corner; cut further in")
    cut = cut.resize((round(width * fit), round(height * fit)), Image.LANCZOS)
    at = ((size[0] - cut.width) // 2, (size[1] - cut.height) // 2)
    card = (*at, at[0] + cut.width - 1, at[1] + cut.height - 1)

    # Drawn four times larger, so the rounded corners come out smooth.
    mask = Image.new("L", (cut.width * 4, cut.height * 4))
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, mask.width - 1, mask.height - 1), radius * 4, fill=255)
    mask = mask.resize(cut.size, Image.LANCZOS)

    shadow = Image.new("L", size)
    drop = 5 * scale
    ImageDraw.Draw(shadow).rounded_rectangle((card[0], card[1] + drop, card[2], card[3] + drop), radius, fill=56 if scheme == "light" else 130)
    shadow = shadow.filter(ImageFilter.GaussianBlur(9 * scale))

    picture = Image.new("RGB", size, STAGE[scheme])
    picture.paste((0, 0, 0), mask=shadow)
    picture.paste(cut, at, mask)
    out = app["home"] / "WhatsNew" / version / f"{slug(title)}-{scheme}.jpg"
    out.parent.mkdir(parents=True, exist_ok=True)
    picture.save(out, quality=88, subsampling=0, optimize=True)
    return out


def pageless(app):
    """The newest version, when none of its highlights has a picture."""
    version, lines = sections((app["home"] / "CHANGELOG.md").read_text())[0]
    folder = app["home"] / "WhatsNew" / version
    return None if any((folder / f"{name}-light.jpg").is_file() for name in highlights(lines)) else version


def main(arguments):
    command, *rest = arguments or [""]
    if command == "stage" and len(rest) == 6 and rest[0] in APPS and rest[1] in SCHEMES:
        name, scheme, shot, box, version, title = rest
        print(stage(APPS[name], scheme, shot, tuple(map(int, box.split(","))), version, title))
    elif command == "check" and len(rest) == 1 and rest[0] in APPS:
        app = APPS[rest[0]]
        found = faults(app)
        print("\n".join(f"error: {fault}" for fault in found) or "What's new: every picture fits its highlight")
        if version := pageless(app):
            print(f"warning: {version} has no picture yet: What's new opens on it as text only")
        return bool(found)
    elif command == "feed" and len(rest) in (2, 3):
        version, base, *hero = rest
        print(feed(APPS["mac"]["home"], version, base.rstrip("/"), *hero), end="")
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
