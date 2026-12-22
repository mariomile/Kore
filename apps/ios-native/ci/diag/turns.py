#!/usr/bin/env python3
"""Measures several builds of the app in turns on one simulator.

  turns.py <simulator id> <vault> <rounds> <name>=<Kore Native.app> ...

Each round launches every build once a note, opens the note and taps into it
twice (a launch's first keyboard, then a later one). Prints the median, the
quartiles and every sample of each `[kore-native] <name> <ms>` line.
"""
import os, re, shutil, statistics, subprocess, sys, tempfile, time
from collections import defaultdict
from pathlib import Path
from urllib.parse import quote

device, vault, rounds = sys.argv[1], Path(sys.argv[2]), int(sys.argv[3])
builds = dict(arg.split("=", 1) for arg in sys.argv[4:])
APP = "app.kore.native.proto"
notes = {"short": "Projects/" + sorted(os.listdir(vault / "Projects"))[0], "300k": "Long/Long note 300 KB.md"}
# `simctl openurl` first asks "Open in Kore Native?" on a fresh simulator: the
# app reads its links from this file instead (PerfBench.watchLinks).
links = Path(tempfile.mkdtemp()) / "links.txt"
samples = defaultdict(lambda: defaultdict(list))


def simctl(*args, check=True):
    return subprocess.run(["xcrun", "simctl", *args], check=check, capture_output=True, text=True).stdout


class Launch:
    def __init__(self):
        simctl("terminate", device, APP, check=False)
        time.sleep(1.5)
        self.log = tempfile.NamedTemporaryFile("w+", suffix=".log")
        self.process = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", device, APP, "-KoreVaultPath", str(vault), "-KorePerfBench", "YES",
                                         "-KoreBenchLinks", str(links)],
                                        stdout=self.log, stderr=subprocess.STDOUT)

    def text(self, start=0):
        return Path(self.log.name).read_text(errors="replace")[start:]

    def wait(self, words, seconds, start=0):
        end = time.time() + seconds
        while time.time() < end:
            if words in self.text(start):
                return True
            time.sleep(0.2)
        print(f"  no {words} in {seconds} s", flush=True)
        return False

    def link(self, link, words, seconds=20):
        start = len(self.text())
        whole = links.with_suffix(".new")
        whole.write_text(link)
        whole.rename(links)
        self.wait(words, seconds, start)
        time.sleep(1.2)
        return self.text(start)

    def close(self):
        simctl("terminate", device, APP, check=False)
        self.process.wait(timeout=20)


def keep(build, step, text):
    for name, value in re.findall(r"\[kore-native\] (\w+) ([0-9.]+)", text):
        samples[f"{step} {name}"][build].append(float(value))


stash = Path(tempfile.mkdtemp())
installed = None


def install(name, app):
    """Each build keeps its own index: two versions of it would make every
    turn read the whole vault again."""
    global installed
    if installed:
        support().rename(stash / installed)
    simctl("install", device, app)
    if (stash / name).exists():
        shutil.rmtree(support(), ignore_errors=True)
        (stash / name).rename(support())
    installed = name


def support():
    return Path(simctl("get_app_container", device, APP, "data").strip()) / "Library/Application Support"


# A build's first launch reads the vault into its index.
for name, app in builds.items():
    install(name, app)
    launch = Launch()
    launch.wait("launch_to_list", 120)
    launch.wait("semantic_index", 600)
    launch.close()



def sampled(title, seconds, act, *target):
    """Runs `act` while `sample` looks at the app every millisecond; prints
    the main thread's calls that took 5 ms or more."""
    out = Path(os.environ.get("RUNNER_TEMP", "/tmp")) / f"sample-{title.replace(' ', '-')}.txt"
    watcher = subprocess.Popen(["sample", *target[:1], str(seconds), "1", *target[1:], "-mayDie", "-file", str(out)],
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
    time.sleep(1.5)
    act()
    try:
        said = watcher.communicate(timeout=120)[0]
    except subprocess.TimeoutExpired:
        watcher.kill()
        said = "sample never finished"
    print(f"\n=== {title} ===", flush=True)
    if not out.exists():
        return print(said)
    main = out.read_text(errors="replace").split("Call graph:")[-1].split("Total number in stack")[0]
    threads = re.split(r"\n(?=    \d+ Thread_)", main)
    main = next((thread for thread in threads if "com.apple.main-thread" in thread or "Main Thread" in thread), threads[0])
    for line in main.splitlines():
        count = re.search(r"(\d+) ", line)
        if count and int(count[1]) >= 5:
            print(re.sub(r"  \(in ([^)]*)\).*", r"  (\1)", line)[:230])


# Where the time goes in the newest build: its launch, a note opening, a tap.
name, app = list(builds.items())[-1]
install(name, app)
for attempt in (1, 2):
    holder = []
    simctl("terminate", device, APP, check=False)
    sampled(f"launch {attempt}", 2, lambda: holder.append(Launch()), "Kore Native", "-wait")
    holder[0].wait("launch_to_list", 60)
    if attempt == 1:
        holder[0].close()
time.sleep(8)
running = subprocess.run(["pgrep", "-n", "-x", "Kore Native"], capture_output=True, text=True).stdout.strip()
sampled("open short", 5, lambda: holder[0].link("korenative://open?path=" + quote(notes["short"]), "note_open_frame"), running)
sampled("first tap", 5, lambda: holder[0].link("korenative://bench?do=focus", "bench_done focus"), running)
sampled("open 300k", 5, lambda: holder[0].link("korenative://open?path=" + quote(notes["300k"]), "note_open_frame"), running)
holder[0].close()

for turn in range(rounds):
    order = list(builds.items())
    for name, app in order if turn % 2 == 0 else reversed(order):
        install(name, app)
        for kind, path in notes.items():
            launch = Launch()
            launch.wait("launch_to_list", 60)
            time.sleep(6)
            if kind == "short":
                keep(name, "launch", launch.text())
            keep(name, f"open {kind}", launch.link("korenative://open?path=" + quote(path), "note_open_frame"))
            for tap in ("first", "later"):
                keep(name, f"tap {kind} {tap}", launch.link("korenative://bench?do=focus", "bench_done focus"))
            launch.close()
    print(f"round {turn + 1} of {rounds}", flush=True)

for name, values in sorted(samples.items()):
    for build in builds:
        got = values.get(build)
        if not got:
            continue
        low, middle, high = statistics.quantiles(got, n=4) if len(got) > 1 else got * 3
        print(f"{name:<44} {build:<8} {statistics.median(got):9.2f}  [{low:.2f} {high:.2f}]  n={len(got)}  {' '.join(f'{v:.2f}' for v in got)}")
