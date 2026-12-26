#!/bin/bash
# Prints the log of the newest full pass of the iPhone flows that ran to its
# end (ios-native-proto.yml, "full, light"), green or red: inventory.py reads
# which flows passed in it. A pass cut short is skipped.
#
#   scripts/tauri-retirement/last-full-pass.sh > ios-pass.log
set -euo pipefail
repo="repos/${GITHUB_REPOSITORY:-mariomile/Kore}"
runs=$(gh api "$repo/actions/workflows/ios-native-proto.yml/runs?branch=claude/project-thread-8mb9ds&event=workflow_dispatch&status=completed&per_page=50" \
  --jq '.workflow_runs[].id')
for run in $runs; do
  job=$(gh api "$repo/actions/runs/$run/jobs" \
    --jq '.jobs[] | select(.name == "iphone (full, light)" and (.conclusion == "success" or .conclusion == "failure")) | .id')
  [ -n "$job" ] || continue
  echo "the last full iPhone pass is run $run" >&2
  # gh refuses a log with colour codes in it unless told so.
  exec gh api --allow-escape-sequences "$repo/actions/jobs/$job/logs"
done
echo "no full iPhone pass found" >&2
exit 1
