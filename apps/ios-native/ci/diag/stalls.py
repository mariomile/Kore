#!/usr/bin/env python3
"""Where the main thread's time goes when a note is saved, a task ticked or
200 notes come in. stalls.py <simulator id> <vault> <Kore Native.app>"""
import re, statistics, subprocess, sys, tempfile, time
from collections import Counter, defaultdict
from pathlib import Path

device, vault, app = sys.argv[1:]
APP = "app.kore.native.proto"
links = Path(tempfile.mkdtemp()) / "link"
CASES = ("save", "tick", "burst")
samples = defaultdict(list)


def simctl(*args, check=True):
    return subprocess.run(["xcrun", "simctl", *args], check=check, capture_output=True, text=True).stdout


class Launch:
    def __init__(self, *flags):
        simctl("terminate", device, APP, check=False)
        time.sleep(1.5)
        links.unlink(missing_ok=True)
        self.log = tempfile.NamedTemporaryFile("w+", suffix=".log")
        self.process = subprocess.Popen(["xcrun", "simctl", "launch", "--console-pty", device, APP, "-KoreVaultPath", vault,
                                         "-KorePerfBench", "YES", "-KoreDiagLinks", str(links), *flags], stdout=self.log, stderr=subprocess.STDOUT)

    def text(self):
        return Path(self.log.name).read_text(errors="replace")

    def wait(self, words, seconds, start=0):
        end = time.time() + seconds
        while time.time() < end:
            if words in self.text()[start:]:
                return self.text()[start:]
            time.sleep(0.1)
        print(f"  no {words} in {seconds} s", flush=True)
        return ""

    def link(self, link):
        ready = links.with_suffix(".new")
        ready.write_text(link)
        ready.rename(links)

    def close(self):
        simctl("terminate", device, APP, check=False)
        self.process.wait(timeout=20)


def tree(text):
    """The main thread's calls of a `sample` file: (depth, count, name)."""
    calls, inside = [], False
    for line in text.splitlines():
        head = re.match(r"^    (\d+) Thread_\S+(.*)", line)
        if head:
            inside = "com.apple.main-thread" in line or "Main Thread" in line
        elif line.startswith("Total number in stack"):
            break
        elif inside and (call := re.match(r"^([ +!:|]*)(\d+) (.+?)  \(in ([^)]+)\)", line)):
            calls.append((len(call[1]), int(call[2]), call[3], call[4]))
    return calls


def report(title, text):
    calls = tree(text)
    total = sum(count for depth, count, *_ in calls if depth == min((c[0] for c in calls), default=0))
    idle = sum(count for _, count, name, _ in calls if name.startswith("mach_msg2_trap"))
    print(f"--- {title}: {total} samples of the main thread, {idle} idle")
    if not calls:
        print("\n".join(line[:160] for line in text.splitlines()[:60]))
        return
    whole, path = Counter(), []
    for depth, count, name, image in calls:
        while path and path[-1][0] >= depth:
            path.pop()
        key = (name[:150], image)
        if key not in [other for _, other in path]:
            whole[key] += count
        path.append((depth, key))
    busy = max(1, total - idle)
    kore = [(c, k) for k, c in whole.items() if k[1].startswith("Kore")]
    rest = [(c, k) for k, c in whole.items() if not k[1].startswith("Kore")]
    for name, rows, most in (("Kore", kore, 45), ("system", rest, 45)):
        print(f"  {name}")
        for count, (call, image) in sorted(rows, reverse=True)[:most]:
            if count >= busy * 0.02:
                print(f"    {100 * count / busy:5.1f}%  {call} ({image})")


simctl("install", device, app)
first = Launch()
first.wait("launch_to_list", 120)
first.wait("semantic_index", 400)
first.close()

SCENES = {"today": "korenative://today", "all": "korenative://all", "search": "korenative://search?q=note"}
for turn in range(3):
    runs = [(scene, strip) for scene in SCENES for strip in ("NO", "YES") if scene != "all" or strip == "NO"]
    for scene, strip in runs if turn % 2 == 0 else reversed(runs):
        launch = Launch("-KoreDiagStrip", strip)
        launch.wait("launch_to_list", 60)
        time.sleep(8)
        launch.link(SCENES[scene])
        time.sleep(3)
        if turn == 0 and scene == "today" and strip == "NO":
            start = len(launch.text())
            launch.link("korenative://bench?do=parse")
            for what, value in re.findall(r"\] (parse_\w+) ([0-9.]+)", launch.wait("bench_done parse", 60, start)):
                samples[what].append(float(value))
        for case in CASES:
            start, name = len(launch.text()), f"{scene}{' strip kept' if strip == 'YES' else ''} {case}"
            launch.link(f"korenative://bench?do={case}")
            if turn == 2 and strip == "NO":
                pid = subprocess.run(["pgrep", "-f", "Kore Native.app/Kore Native"], capture_output=True, text=True).stdout.split()
                out = Path(tempfile.mkdtemp()) / "sample.txt"
                subprocess.run(["sample", pid[-1] if pid else "0", "5", "1", "-mayDie", "-file", str(out)], capture_output=True)
                report(name, out.read_text(errors="replace") if out.exists() else "no sample")
                launch.wait(f"bench_done {case}", 60, start)
            else:  # a profiled run is slower: not timed
                text = launch.wait(f"bench_done {case}", 60, start)
                for line in re.findall(r"bench_error.*", text):
                    print(f"  {name}: {line}")
                for what, value in re.findall(r"\] ((?:note|long)_save(?:_indexed)?|task_tick|search_quiet|search_burst(?:_full)?|\w+_stall_max|main_stall) ([0-9.]+)", text):
                    samples[f"{name} {what}"].append(float(value))
        launch.close()
    print(f"round {turn + 1} of 3", flush=True)

for name, got in sorted(samples.items()):
    if len(got) > 1:
        low, middle, high = statistics.quantiles(got, n=4)
        print(f"{name:<44} median {middle:7.2f}  [{low:.2f} {high:.2f}]  max {max(got):7.2f}  sum {sum(got):8.0f}  n={len(got)}")
