#!/usr/bin/env python3
"""The first tap into the 300 KB note, with the keyboard's bar made ahead and
made by the tap: one build, one switch, so nothing else differs.

  taps.py <simulator id> <vault> <Kore Native.app> <taps of each>

Prints every tap's parts in the order they were taken, then the medians.
"""
import os, random, re, statistics, sys, time
from pathlib import Path
from urllib.parse import quote

from bench_app import Launch, simctl

device, vault, app, count = sys.argv[1], Path(sys.argv[2]), sys.argv[3], int(sys.argv[4])
modes = {"ahead": (), "late": ("-KoreBenchLateBar", "YES")}
note = "korenative://open?path=" + quote("Long/Long note 300 KB.md")
SHOWN = ["focus_ready", "focus_ours", "tap_became", "tap_became_cpu", "tap_scrolled", "tap_next_turn", "tap_will_show", "tap_cpu"]


def opened(mode):
    launch = Launch(device, vault, args=modes[mode])
    launch.wait("launch_to_list", 120)
    time.sleep(6)
    return launch


simctl("install", device, app)
# The first launch reads the vault into its index.
launch = Launch(device, vault)
launch.wait("launch_to_list", 120)
launch.wait("semantic_index", 600)
launch.close()

# Each pair in an order of its own, the same at every run.
order = random.Random(7)
taps = {mode: [] for mode in modes}
print("pair mode   load " + " ".join(f"{name:>15}" for name in SHOWN), flush=True)
for pair in range(count):
    for mode in order.sample(list(modes), 2):
        launch = opened(mode)
        launch.link(note, "note_open_frame")
        said = dict(re.findall(r"\[kore-native\] (\w+) ([0-9.]+)", launch.link("korenative://bench?do=focus", "bench_done focus")))
        launch.close()
        taps[mode].append(said)
        print(f"{pair + 1:<4} {mode:<6} {os.getloadavg()[0]:4.1f} " + " ".join(f"{said.get(name, '-'):>15}" for name in SHOWN), flush=True)

print()
for name in SHOWN:
    for mode in modes:
        got = [float(tap[name]) for tap in taps[mode] if name in tap]
        if len(got) > 1:
            low, middle, high = statistics.quantiles(got, n=4)
            print(f"{name:<16} {mode:<6} {middle:8.2f}  [{low:.2f} {high:.2f}]  n={len(got)}")
    pairs = [float(a[name]) - float(b[name]) for a, b in zip(taps["ahead"], taps["late"]) if name in a and name in b]
    if pairs:
        print(f"{name:<16} ahead - late, pair by pair: {statistics.median(pairs):+.2f}, higher in {sum(d > 0 for d in pairs)} of {len(pairs)}")
slow = {mode: sum(float(tap.get("focus_ready", 0)) > 200 for tap in taps[mode]) for mode in modes}
print("over 200 ms:", ", ".join(f"{mode} {slow[mode]} of {len(taps[mode])}" for mode in modes))
