"""One launch of the app under the bench, its links and its log."""
import subprocess, tempfile, time
from pathlib import Path

APP = "app.kore.native.proto"
# `simctl openurl` first asks "Open in Kore Native?" on a fresh simulator: the
# app reads its links from this file instead (PerfBench.watchLinks).
links = Path(tempfile.mkdtemp()) / "links.txt"


def simctl(*args, check=True):
    return subprocess.run(["xcrun", "simctl", *args], check=check, capture_output=True, text=True).stdout


class Launch:
    def __init__(self, device, vault, *flags, args=()):
        self.device = device
        simctl("terminate", device, APP, check=False)
        time.sleep(1.5)
        self.log = tempfile.NamedTemporaryFile("w+", suffix=".log")
        self.process = subprocess.Popen(["xcrun", "simctl", "launch", *flags, "--console-pty", device, APP, "-KoreVaultPath", str(vault), "-KorePerfBench", "YES",
                                         "-KoreBenchLinks", str(links), *args],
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
        simctl("terminate", self.device, APP, check=False)
        self.process.wait(timeout=20)
