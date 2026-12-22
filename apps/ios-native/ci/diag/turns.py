#!/usr/bin/env python3
"""Searches in several builds of the app, in turns on one simulator.

  turns.py <simulator id> <vault> <rounds> <name>=<Kore Native.app> ...

Prints the median, quartiles and mean of `lap_looked_up` (the words changing
to the notes found), `search_results` (to the frame that shows them) and
`drawn` (between the two).
"""
import re, shutil, statistics, subprocess, sys, tempfile, time
from collections import defaultdict
from pathlib import Path

device, vault, rounds = sys.argv[1], Path(sys.argv[2]), int(sys.argv[3])
builds = dict(arg.split("=", 1) for arg in sys.argv[4:])
APP = "app.kore.native.proto"
QUERIES = "design metric swift budget layout quiet trust graph".split() * 4 + ["quiet trust", "swift budget"] * 4
samples = defaultdict(lambda: defaultdict(list))
links = Path(tempfile.mkdtemp()) / "link"
stash, installed = Path(tempfile.mkdtemp()), None


def simctl(*args, check=True):
    return subprocess.run(["xcrun", "simctl", *args], check=check, capture_output=True, text=True).stdout


def support():
    return Path(simctl("get_app_container", device, APP, "data").strip()) / "Library/Application Support"


def install(name, app):
    """Each build keeps its own index, or every turn would read the vault again."""
    global installed
    if installed:
        support().rename(stash / installed)
    simctl("install", device, app)
    if (stash / name).exists():
        shutil.rmtree(support(), ignore_errors=True)
        (stash / name).rename(support())
    installed = name


class Launch:
    def __init__(self):
        simctl("terminate", device, APP, check=False)
        time.sleep(1.5)
        links.unlink(missing_ok=True)
        self.log = tempfile.NamedTemporaryFile("w+", suffix=".log")
        self.process = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", device, APP, "-KoreVaultPath", str(vault),
                                         "-KorePerfBench", "YES", "-KoreDiagLinks", str(links)], stdout=self.log, stderr=subprocess.STDOUT)

    def wait(self, words, seconds, start=0):
        end = time.time() + seconds
        while time.time() < end:
            text = Path(self.log.name).read_text(errors="replace")[start:]
            if words in text:
                return text
            time.sleep(0.1)
        print(f"  no {words} in {seconds} s", flush=True)
        return ""

    def link(self, link, words, seconds=15):
        start = len(Path(self.log.name).read_text(errors="replace"))
        ready = links.with_suffix(".new")
        ready.write_text(link)
        ready.rename(links)
        text = self.wait(words, seconds, start)
        time.sleep(0.4)
        return text

    def close(self):
        simctl("terminate", device, APP, check=False)
        self.process.wait(timeout=20)


for name, app in builds.items():
    install(name, app)
    launch = Launch()
    launch.wait("launch_to_list", 120)
    launch.wait("semantic_index", 400)
    launch.close()

for turn in range(rounds):
    order = list(builds.items())
    for name, app in order if turn % 2 == 0 else reversed(order):
        install(name, app)
        launch = Launch()
        launch.wait("launch_to_list", 60)
        time.sleep(8)
        if not launch.link("korenative://search?q=note", "search_results"):
            sys.exit(f"{name}: no search")
        for query in QUERIES:
            text = launch.link("korenative://search?q=" + query.replace(" ", "%20"), "search_results")
            got = dict(re.findall(r"\[kore-native\] (lap_looked_up|search_results) ([0-9.]+)", text))
            if len(got) == 2:
                kind = "two words" if " " in query else "one word"
                found, shown = float(got["lap_looked_up"]), float(got["search_results"])
                for step, value in (("found", found), ("shown", shown), ("drawn", shown - found)):
                    samples[f"{kind} {step}"][name].append(value)
        if name != "old":  # it has no store cases
            for case in ("save", "tick", "burst"):
                text = launch.link(f"korenative://bench?do={case}", f"bench_done {case}", 60)
                for line in re.findall(r"\[kore-native\] bench_error.*", text):
                    print(f"  {name} {case}: {line}")
                for what, value in re.findall(r"\[kore-native\] ((?:note|long)_save(?:_indexed)?|task_tick|search_quiet|search_burst(?:_full)?|\w+_stall_max|main_stall|main_read) ([0-9.]+)", text):
                    samples[f"{case} {what}"][name].append(float(value))
        launch.close()
    print(f"round {turn + 1} of {rounds}", flush=True)

for name, values in sorted(samples.items()):
    for build in builds:
        got = values.get(build, [])
        if len(got) > 1:
            low, middle, high = statistics.quantiles(got, n=4)
            p95 = sorted(got)[int((len(got) - 1) * 0.95)]
            print(f"{name:<24} {build:<6} median {middle:7.2f}  [{low:.2f} {high:.2f}]  mean {statistics.mean(got):7.2f}  p95 {p95:7.2f}  n={len(got)}")
