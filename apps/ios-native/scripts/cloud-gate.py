#!/usr/bin/env python3
"""Prints the parts of the release gate (gate-stages.sh) that passed in the cloud
on the commit checked out here: the green "gate (<part>)" jobs of
ios-native-proto.yml. Nothing when a file here differs from that commit, or when
GitHub does not answer: the gate then runs those parts here. Fails while a part
is still on its way, or hours of tests would start here for nothing.

The repo is public, so it asks without an account, and with curl, because a
Mac's python3 can lack the certificates.
"""

import json
import os
import re
import subprocess
import sys

API = os.environ.get("GATE_API", "https://api.github.com/repos/mariomile/Kore/actions")


def git(*words):
    here = os.path.dirname(os.path.abspath(__file__))
    return subprocess.run(["git", *words], cwd=here, check=True, capture_output=True, text=True).stdout.strip()


def ask(path):
    command = ["curl", "-fsS", "--max-time", "30", "--retry", "2", f"{API}/{path}"]
    answer = subprocess.run(command, stdout=subprocess.PIPE, text=True)
    if answer.returncode:
        print("cloud gate: GitHub did not answer", file=sys.stderr)
        sys.exit(0)
    return json.loads(answer.stdout)


if git("status", "--porcelain"):
    print("cloud gate: files here differ from the commit, so the cloud's pass does not count", file=sys.stderr)
    sys.exit(0)

sha = git("rev-parse", "HEAD")
ends = {}
for run in ask(f"workflows/ios-native-proto.yml/runs?head_sha={sha}&per_page=100")["workflow_runs"]:
    if run["head_sha"] != sha:
        continue
    for job in ask(f"runs/{run['id']}/jobs?per_page=100")["jobs"]:
        part = re.fullmatch(r"gate \((\w+)\)", job["name"])
        if part:
            ends.setdefault(part[1], set()).add(job["conclusion"])

waiting = [part for part, seen in ends.items() if None in seen and "success" not in seen]
if waiting:
    sys.exit(
        f"cloud gate: still on its way: {', '.join(waiting)}. "
        "Start again when it ends, or with GATE_CLOUD=no to run it here"
    )
for part, seen in ends.items():
    if "success" in seen:
        print(part)
