#!/usr/bin/env python3
"""Prints why the app stopped and the first frames of the crashed thread, for
each crash report (.ips) named on the command line."""
import json
import sys

for path in sys.argv[1:]:
    with open(path) as report:
        report.readline()
        crash = json.load(report)
    images = crash.get("usedImages", [])
    print(path, crash.get("exception", {}), crash.get("asi", {}), sep="\n")
    for thread in crash.get("threads", []):
        if not thread.get("triggered"):
            continue
        for frame in crash.get("lastExceptionBacktrace", []) + thread["frames"][:40]:
            image = images[frame["imageIndex"]].get("name", "?")
            print(f"  {image}  {frame.get('symbol', hex(frame['imageOffset']))}  {frame.get('sourceFile', '')}:{frame.get('sourceLine', '')}")
