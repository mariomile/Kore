#!/usr/bin/env python3
"""The speed files of real devices as one table: median, 95th percentile and
worst, by action.

  bench/speed-table.py iphone.json mac.json [--since 2026-12-22] [--version 0.3.45]

Each file is `speed.json` (KoreNative/Speed/SpeedLog.swift): counts in buckets
5% apart, so a median is right to about 2.5%; the worst is exact. A row with
fewer than 20 times has no 95th percentile worth reading, and shows none.
"""
import argparse, collections, json, math

# Goal in ms, from AGENTS.md (Speed first) and the plan.
ROWS = [
    ("launch", "Launch to first frame", 500), ("launchOwn", "Launch, Kore's own part", None), ("launchList", "Launch to the note list", None),
    ("noteSmall", "Note open, under 20 KB", 100), ("noteMedium", "Note open, 20 to 100 KB", 100), ("noteLarge", "Note open, over 100 KB", 100),
    ("note", "Note open, page still there", 50),
    ("pageDaily", "Page: Daily", 50), ("pageAllNotes", "Page: All notes", 50), ("pageTasks", "Page: Tasks", 50), ("pageGraph", "Page: Graph", 50),
    ("pageType", "Page: type or collection", 50), ("pageFolder", "Page: folder", 50), ("pageSettings", "Settings", 50), ("pageOther", "Page: any other", 50),
    ("tab", "Tab switch", 50), ("split", "Split", 50), ("month", "Month", 50), ("sidebar", "Sidebar", 50),
    ("fold", "Properties or backlinks, open or close", 50),
    ("search", "Search results", 30), ("save", "Save", 50), ("keystroke", "Keystroke", 16), ("scroll", "Scroll", None), ("input", "Hover, press", None),
    ("stall", "Main thread busy over 50 ms", None),
    ("systemLaunch", "Apple: launch", None), ("systemHang", "Apple: hang", None), ("systemScrollHitch", "Apple: scroll hitch, ms per s", None),
    ("systemCrash", "Apple: crashes", None),
]
LABEL = {name: label for name, label, _ in ROWS}


def value(buckets, share, worst, floor, step):
    total = sum(buckets.values())
    rank, seen = math.ceil(total * share), 0
    for bucket in sorted(buckets):
        seen += buckets[bucket]
        if seen >= rank:
            return min(worst, floor * step ** (bucket + 0.5))


def table(path, since, version):
    data = json.load(open(path))
    if data["format"] != 1:
        raise SystemExit(f"{path}: format {data['format']}, this script reads 1")
    rows = [row for row in data["rows"] if row["day"] >= since and version in ("", row["version"])]
    sums, during = {}, collections.Counter()
    for row in rows:
        into = sums.setdefault(row["action"], dict(buckets=collections.Counter(), worst=0, frames=0, lost=0))
        into["buckets"].update({int(bucket): count for bucket, count in row["buckets"].items()})
        into["worst"] = max(into["worst"], row["worst"])
        into["frames"] += row["frames"]
        into["lost"] += row["lost"]
        if row["action"] == "stall":
            during[row.get("during")] += sum(row["buckets"].values())
    days = sorted({row["day"] for row in rows})
    print(f"\n### {data['device']}, OS {data['system']}, {len(days)} day(s) {days[0] + ' to ' + days[-1] if days else ''}, Kore {', '.join(sorted({row['version'] for row in rows}))}\n")
    print("| Action | Times | Median ms | 95% ms | Worst ms | Goal ms | Frames lost |")
    print("|---|---:|---:|---:|---:|---:|---:|")
    for name, label, goal in ROWS + [(name, name, None) for name in sorted(sums) if name not in LABEL]:
        if name not in sums:
            continue
        found = sums[name]
        times = sum(found["buckets"].values())
        median, high = (value(found["buckets"], share, found["worst"], data["floor"], data["step"]) if times else None for share in (0.5, 0.95))
        ms = lambda time: "" if time is None or name == "systemCrash" else f"{time:.0f}" if time >= 10 else f"{time:.1f}"
        mark = " **over**" if goal and median and median > goal else ""
        lost = f"{found['lost']} of {found['frames']} ({found['lost'] / found['frames']:.1%})" if found["frames"] else ""
        print(f"| {label} | {times or ''} | {ms(median)}{mark} | {ms(high) if times >= 20 else ''} | {ms(found['worst'] if times else None)} | {goal or ''} | {lost} |")
    if during:
        print("\nBusy over 50 ms, by the action it fell in: " + ", ".join(f"{LABEL.get(action, 'nothing under way')} {count}" for action, count in during.most_common()))


if __name__ == "__main__":
    ask = argparse.ArgumentParser()
    ask.add_argument("files", nargs="+")
    ask.add_argument("--since", default="")
    ask.add_argument("--version", default="")
    options = ask.parse_args()
    for path in options.files:
        table(path, options.since, options.version)
