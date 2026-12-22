#!/usr/bin/env python3
"""Where a share waits, in ms, from the sheet's own signposts (ShareTiming).

  xcrun simctl spawn <udid> log stream --signpost --level debug --style ndjson \
    --predicate 'subsystem == "app.kore.native.share"' > log.ndjson
  ci/share-timing.py log.ndjson

A cold share also counts from the start of its process, a warm one from the
sheet being made.
"""
import json
import statistics
import sys
from datetime import datetime

shares, going = [], {}
for line in open(sys.argv[1]):
    try:
        entry = json.loads(line)
        step, since_start = entry["eventMessage"].split()
        at = datetime.strptime(entry["timestamp"], "%Y-%m-%d %H:%M:%S.%f%z").timestamp() * 1000
    except (ValueError, KeyError):
        continue  # The stream's own header, or a line cut at the end.
    process = entry["processID"]
    if step == "opened":
        going[process] = {"cold": process not in going, "started": at - int(since_start)}
        shares.append(going[process])
    # The first of each: the form is drawn again as it fills in.
    if process in going:
        going[process].setdefault(step, at)

columns = {
    "start>drawn": ("started", "drawn"),
    "opened>made": ("opened", "made"),
    "opened>drawn": ("opened", "drawn"),
    "opened>read": ("opened", "read"),
    "save>saved": ("save", "saved"),
}


def spans(share):
    return {
        name: share[end] - share[begin]
        for name, (begin, end) in columns.items()
        if begin in share and end in share and (share["cold"] or begin != "started")
    }


def row(label, values):
    print(f"{label:<14}" + "".join(f"{values[name]:>14.0f}" if name in values else f"{'-':>14}" for name in columns))


print(f"{'':<14}" + "".join(f"{name:>14}" for name in columns))
for number, share in enumerate(shares, 1):
    row(f"{number} {'cold' if share['cold'] else 'warm'}", spans(share))
for kind in ("cold", "warm"):
    found = [spans(share) for share in shares if share["cold"] == (kind == "cold")]
    row(f"median {kind}", {name: statistics.median([span[name] for span in found if name in span])
                           for name in columns if any(name in span for span in found)})
if not shares:
    sys.exit("no share was timed")
