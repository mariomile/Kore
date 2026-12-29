#!/bin/sh
# Prints the parts of the release gate (gate-stages.sh) that passed in the cloud
# on exactly this code: the green "gate (<part>)" jobs of ios-native-proto.yml
# on the commit checked out here. Nothing when a file under apps/ios-native
# differs from that commit, or when GitHub does not answer: the gate then runs
# those parts here. The repo is public, so it asks without an account.
set -eu
cd "$(dirname "$0")/.."
api="${GATE_API:-https://api.github.com/repos/mariomile/Kore/actions}"

[ -z "$(git status --porcelain -- .)" ] || { echo "cloud gate: files here differ from the commit, so the cloud's pass does not count" >&2; exit 0; }
sha="$(git rev-parse HEAD)"
runs="$(curl -fsS --retry 2 "$api/workflows/ios-native-proto.yml/runs?head_sha=$sha&per_page=100")" \
  || { echo "cloud gate: GitHub did not answer" >&2; exit 0; }
for run in $(printf '%s' "$runs" | python3 -c '
import json, sys
print(*(run["id"] for run in json.load(sys.stdin)["workflow_runs"] if run["head_sha"] == sys.argv[1]))' "$sha"); do
  curl -fsS --retry 2 "$api/runs/$run/jobs?per_page=100" | python3 -c '
import json, re, sys
for job in json.load(sys.stdin)["jobs"]:
    part = re.fullmatch(r"gate \((units|light|dark)\)", job["name"])
    if part and job["conclusion"] == "success":
        print(part[1])' || echo "cloud gate: run $run did not answer" >&2
done | sort -u
