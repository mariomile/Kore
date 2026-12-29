#!/usr/bin/env python3
"""Runs xcodebuild's tests and says at once what happens: every verdict as it
comes, and, when a test hangs, what the app was doing.

  ci/watched-tests.py <log> <lines to print, a regex> -- xcodebuild ...

xcodebuild's own time limit does not stop a test whose app is frozen: on
2026-12-24 one held the Mac for 69 minutes and the job died with no verdict.
After SILENT seconds without a word from a test, or LONGEST in all, this prints the
stacks of the app and of the test's runner and ends them; xcodebuild counts
that test as failed and goes on with the next. A run with a hang is never green.

An app can also freeze without going silent: each flow gives up on it in 110
seconds and the next one starts (45 in a row on 2026-12-25). FROZEN of them in
a row stop the run the same way.

The Mac itself can freeze: every test then starts and is given up on with no
verdict at all (63 minutes lost so on 2026-12-26, WindowServer had hung).
MUTE of them in a row stop the run too.

Every NOTE seconds it says where the run is and how the Mac is doing, so a slow
run shows where its time went. After KORE_TEST_MINUTES the run stops, red, with
its result bundle closed.
"""
import os
import pathlib
import re
import signal
import subprocess
import sys
import tempfile
import threading
import time

SILENT = int(os.environ.get("KORE_TEST_SILENT", 240))
# The longest time a flow asks for itself (AgentModelFlowUITests) is 600.
LONGEST = int(os.environ.get("KORE_TEST_LONGEST", 660))
HANGS = int(os.environ.get("KORE_TEST_HANGS", 3))
FROZEN = int(os.environ.get("KORE_TEST_FROZEN", 5))
MUTE = int(os.environ.get("KORE_TEST_MUTE", 3))
NOTE = int(os.environ.get("KORE_TEST_NOTE", 120))
MINUTES = float(os.environ.get("KORE_TEST_MINUTES", "inf"))
# In the order they are ended: the app first, so its test can still fail by itself.
# By path: pgrep cuts a bare name at 16 letters.
SUSPECTS = ["MacOS/Kore Native", "MacOS/KoreMacUITests-Runner"]
# The kore CLI while it fetches the agents' model: AgentModelFlowUITests waits for it.
DOWNLOAD = "MacOS/kore model"
CASE = re.compile(r"Test Case '(.*)' (started|passed|failed|skipped)")
NO_ANSWER = "Timed out while evaluating UI query"


def pids(name):
    found = subprocess.run(["pgrep", "-f", name], capture_output=True, text=True)
    return [int(pid) for pid in found.stdout.split()]


def said(*command):
    try:
        return subprocess.run(command, capture_output=True, text=True, errors="replace", timeout=10).stdout.strip()
    except (OSError, subprocess.TimeoutExpired):
        return ""


def the_mac():
    """Load, memory and the busiest programs, on one line."""
    free = said("memory_pressure", "-Q").rpartition(":")[2].strip() or "?"
    swap = re.search(r"used = (\S+)", said("sysctl", "-n", "vm.swapusage"))
    busy = [line.split(None, 1) for line in said("ps", "-Aro", "pcpu=,comm=").splitlines()[:3]]
    names = ", ".join(f"{name.rpartition('/')[2]} {share}%" for share, name in busy)
    return f"load {os.getloadavg()[0]:.1f}, memory free {free}, swap {swap[1] if swap else '?'}, busiest {names}"


def show_stack(name, pid):
    print(f"::group::{name} ({pid}) while it hung")
    with tempfile.TemporaryDirectory() as folder:
        report = pathlib.Path(folder) / "stack.txt"
        try:
            # -mayDie keeps the names when the process goes away meanwhile.
            subprocess.run(["sample", str(pid), "2", "-mayDie", "-file", str(report)], capture_output=True, timeout=60)
            print("\n".join(report.read_text(errors="replace").splitlines()[:260]))
        except (OSError, subprocess.TimeoutExpired) as problem:
            print(f"no stack: {problem}")
    print("::endgroup::", flush=True)


class Watch:
    def __init__(self, command):
        self.build = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace", start_new_session=True)
        self.test, self.testing = "before the first test", False
        self.began = self.noted = self.heard = self.since = time.monotonic()
        self.done = 0
        self.hung = []
        self.unanswered, self.frozen = False, 0
        self.mute = 0

    def hear(self, line):
        self.heard = time.monotonic()
        self.unanswered = self.unanswered or NO_ANSWER in line
        if case := CASE.search(line):
            started = case[2] == "started"
            # A start right after a start: the test before got no verdict.
            if not started:
                self.mute = 0
            elif self.testing:
                self.mute += 1
            self.test, self.testing, self.since = case[1], started, self.heard
            if self.testing:
                self.unanswered = False
            else:
                self.done += 1
                self.frozen = self.frozen + 1 if self.unanswered else 0

    def look(self):
        while self.build.poll() is None:
            time.sleep(1)
            now = time.monotonic()
            if now - self.noted > NOTE:
                self.noted = now
                print(f"[watch] {time.strftime('%H:%M:%SZ', time.gmtime())} {self.done} done, {int(now - self.since)} s in {self.test}; {the_mac()}", flush=True)
                # Twice a download stayed at 100% for 8 minutes, both on a Mac that froze later.
                if now - self.since > NOTE:
                    for pid in pids(DOWNLOAD):
                        show_stack(DOWNLOAD, pid)
            if now - self.began > MINUTES * 60:
                print(f"::error::out of time: {self.done} tests done, {self.test} under way", flush=True)
                self.hung.append(self.test)
                self.stop(f"{MINUTES:g} minutes are over")
                return
            if (self.testing and now - self.heard > SILENT) or now - self.since > LONGEST:
                if not self.end_hang(int(now - self.since)):
                    return
            elif self.mute >= MUTE:
                print(f"::error::hung: {self.mute} tests in a row ended with no verdict", flush=True)
                self.hung.append(self.test)
                self.stop("the Mac no longer runs tests")
                return
            # Once the next test has its app up, so there is a stack to read.
            elif self.testing and self.frozen >= FROZEN and now - self.since > 30:
                print(f"::error::hung: {self.frozen} tests in a row got no answer from the app", flush=True)
                self.hung.append(self.test)
                for name in SUSPECTS:
                    for pid in pids(name):
                        show_stack(name, pid)
                self.stop("the app is frozen")
                return

    def end_hang(self, seconds):
        again = self.hung[-1:] == [self.test]
        self.hung.append(self.test)
        print(f"::error::hung: {self.test}, {seconds} s in it", flush=True)
        alive = [(name, pid) for name in SUSPECTS for pid in pids(name)]
        for name, pid in alive:
            show_stack(name, pid)
        if len(self.hung) >= HANGS or not alive:
            self.stop("too many hangs" if alive else "neither the app nor the runner is there")
            return False
        for name, pid in alive:
            if again or name == alive[0][0]:
                try:
                    os.kill(pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
        self.heard = self.since = time.monotonic()
        return True

    def stop(self, reason):
        print(f"error: the run stops here: {reason}", flush=True)
        # As ctrl-c does: xcodebuild still closes its result bundle.
        os.killpg(self.build.pid, signal.SIGINT)
        try:
            self.build.wait(60)
        except subprocess.TimeoutExpired:
            os.killpg(self.build.pid, signal.SIGKILL)

    def tell(self, log_path, shown):
        listing = False
        with open(log_path, "w", buffering=1) as log:
            for line in self.build.stdout:
                self.hear(line)
                log.write(line)
                # xcodebuild's last word: the tests that failed, with those that
                # ran out of time, which print no "failed" line of their own.
                listing = line.startswith("Failing tests:") or (listing and line.startswith("\t"))
                if listing or shown.search(line):
                    print(line, end="", flush=True)


def main():
    log_path, shown, _, *command = sys.argv[1:]
    watch = Watch(command)
    reader = threading.Thread(target=watch.tell, args=(log_path, re.compile(shown)), daemon=True)
    reader.start()
    watch.look()
    # Not for ever: a program xcodebuild left behind can hold its output open
    # (78 minutes lost so on 2026-12-26).
    reader.join(60)
    code = watch.build.wait()
    if watch.hung:
        print("error: hung: " + ", ".join(dict.fromkeys(watch.hung)))
    sys.exit(code or (1 if watch.hung else 0))


if __name__ == "__main__":
    main()
