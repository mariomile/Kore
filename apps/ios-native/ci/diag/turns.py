#!/usr/bin/env python3
"""Measures several builds of the app in turns on one simulator.

  turns.py <simulator id> <vault> <rounds> <name>=<Kore Native.app> ...

Each round launches every build once a note, opens the note and taps into it
twice (a launch's first keyboard, then a later one). Prints the median, the
quartiles and every sample of each `[kore-native] <name> <ms>` line.
"""
import os, pty, re, select, shutil, signal, statistics, subprocess, sys, tempfile, time
from collections import defaultdict
from pathlib import Path
from urllib.parse import quote

from bench_app import APP, Launch, simctl

device, vault, rounds = sys.argv[1], Path(sys.argv[2]), int(sys.argv[3])
builds = dict(arg.split("=", 1) for arg in sys.argv[4:])
notes = {"short": "Projects/" + sorted(os.listdir(vault / "Projects"))[0], "300k": "Long/Long note 300 KB.md"}
samples = defaultdict(lambda: defaultdict(list))


def running():
    """The app's process on this simulator, never the Mac app of the same name."""
    end = time.time() + 20
    while time.time() < end:
        found = subprocess.run(["pgrep", "-n", "-f", f"CoreSimulator/Devices/{device}/.*/Kore Native.app/Kore Native"], capture_output=True, text=True).stdout.strip()
        if found:
            return found
        time.sleep(0.1)
    return ""


def cpu(pid):
    """Seconds of processor time the app has used so far."""
    said = subprocess.run(["ps", "-o", "time=", "-p", pid], capture_output=True, text=True).stdout.strip()
    return sum(float(part) * 60 ** power for power, part in enumerate(reversed(said.replace("-", ":").split(":")))) if said else None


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
    launch = Launch(device, vault)
    launch.wait("launch_to_list", 120)
    launch.wait("semantic_index", 600)
    launch.close()



def tree(lines, least):
    """The main thread's calls of `least` ms and up, only where they part
    ways or enter Kore's code: a whole tree is mostly single file."""
    rows, kids, parent, open_ = [], [], [], []
    for line in lines:
        found = re.match(r"^([\s+!:|]*)(\d+) (.*)$", line)
        if not found:
            continue
        rows.append((len(found[1]), int(found[2]), re.sub(r"  \(in ([^)]*)\).*", r"  (\1)", found[3])))
        kids.append([])
        while open_ and rows[open_[-1]][0] >= rows[-1][0]:
            open_.pop()
        parent.append(open_[-1] if open_ else None)
        if open_:
            kids[open_[-1]].append(len(rows) - 1)
        open_.append(len(rows) - 1)

    def show(row, depth):
        _, count, name = rows[row]
        if count < least or "mach_msg" in name:
            return
        big = [kid for kid in kids[row] if rows[kid][1] >= least]
        said = ("(Kore" in name and "???" not in name) or len(big) != 1 or count - rows[big[0]][1] >= least
        if said:
            print("  " * depth + f"{count} {name[:150]}")
        for kid in big:
            show(kid, depth + said)

    for row, above in enumerate(parent):
        if above is None:
            show(row, 0)


def sampled(title, seconds, act, *target):
    """Runs `act` while `sample` looks at the app every millisecond."""
    out = Path(os.environ.get("RUNNER_TEMP", "/tmp")) / f"sample-{title.replace(' ', '-')}.txt"
    screen, end = pty.openpty()
    watcher = subprocess.Popen(["sample", *target[:1], str(seconds), "1", *target[1:], "-mayDie", "-file", str(out)],
                               stdout=end, stderr=end)
    os.close(end)
    said, since = "", time.time()
    while time.time() - since < 30 and "ampling process" not in said and "aiting for" not in said:
        if select.select([screen], [], [], 0.5)[0]:
            said += os.read(screen, 4096).decode(errors="replace")
    # Its first attach to an app starts seconds after it is asked.
    time.sleep(3)
    act()
    # Read on, or a full terminal would hold `sample` up.
    while time.time() - since < 180 and watcher.poll() is None:
        if select.select([screen], [], [], 0.5)[0]:
            try:
                said += os.read(screen, 4096).decode(errors="replace")
            except OSError:
                break
    watcher.kill() if watcher.poll() is None and time.time() - since >= 180 else watcher.wait(timeout=60)
    print(f"\n=== {title} ===", flush=True)
    if not out.exists():
        return print(said)
    main = out.read_text(errors="replace").split("Call graph:")[-1].split("Total number in stack")[0]
    threads = re.split(r"\n(?=    \d+ Thread_)", main)
    main = next((thread for thread in threads if "com.apple.main-thread" in thread or "Main Thread" in thread), threads[0])
    tree(main.splitlines(), 8)


# Where the time goes in the newest build: its launch, a note opening, a tap.
name, app = list(builds.items())[-1]
install(name, app)
# The launch is held at its first instruction until the sampler is there.
launch = Launch(device, vault, "--wait-for-debugger")
held = running()
if held:
    sampled("launch", 9, lambda: os.kill(int(held), signal.SIGCONT), held)
if not held or not launch.wait("launch_to_list", 20):
    print("  the held launch did not go on: no launch sample")
    launch.close()
    launch = Launch(device, vault)
    launch.wait("launch_to_list", 60)
time.sleep(8)
app_id = running()
sampled("open short", 7, lambda: launch.link("korenative://open?path=" + quote(notes["short"]), "note_open_frame"), app_id)
sampled("first tap", 7, lambda: launch.link("korenative://bench?do=focus", "bench_done focus"), app_id)
sampled("open 300k", 7, lambda: launch.link("korenative://open?path=" + quote(notes["300k"]), "note_open_frame"), app_id)
launch.close()

def quiet():
    """Waits up to two minutes for the machine to be nearly idle."""
    end = time.time() + 120
    while os.getloadavg()[0] > 6 and time.time() < end:
        time.sleep(5)
    return os.getloadavg()[0]


for turn in range(rounds):
    load = quiet() if not os.environ.get("CI") else os.getloadavg()[0]
    order = list(builds.items())
    for name, app in order if turn % 2 == 0 else reversed(order):
        install(name, app)
        for kind, path in notes.items():
            began = time.time()
            launch = Launch(device, vault)
            launch.wait("launch_to_list", 60)
            time.sleep(6)
            if kind == "short":
                keep(name, "launch", launch.text())
                # `Launch` closes the last app first, for a second and a half.
                time.sleep(max(0, began + 16.5 - time.time()))
                if (used := cpu(running())) is not None:
                    samples["launch cpu_seconds_in_15"][name].append(used)
            keep(name, f"open {kind}", launch.link("korenative://open?path=" + quote(path), "note_open_frame"))
            for tap in ("first", "later"):
                keep(name, f"tap {kind} {tap}", launch.link("korenative://bench?do=focus", "bench_done focus"))
            launch.close()
    # The system's own share: the same first tap with none of Kore in it.
    launch = Launch(device, vault)
    launch.wait("launch_to_list", 60)
    time.sleep(6)
    keep(name, "control", launch.link("korenative://bench?do=control", "bench_done control"))
    launch.close()
    print(f"round {turn + 1} of {rounds}, load {load:.1f} at its start", flush=True)

for name, values in sorted(samples.items()):
    for build in builds:
        got = values.get(build)
        if not got:
            continue
        low, middle, high = statistics.quantiles(got, n=4) if len(got) > 1 else got * 3
        print(f"{name:<44} {build:<8} {statistics.median(got):9.2f}  [{low:.2f} {high:.2f}]  n={len(got)}  {' '.join(f'{v:.2f}' for v in got)}")
