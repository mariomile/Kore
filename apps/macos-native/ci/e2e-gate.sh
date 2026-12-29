#!/bin/bash
# Waits until a commit has passed the end-to-end flows its release owes: a green
# "mac (full)" job of macos-native-proto.yml on that exact sha, which sums the
# Macs that share the pass, or "mac (fast)" for a small change since a full pass
# (scripts/native-lane.mjs). A scoped run (a feature branch's smoke flows) never
# opens it. Each run answers with its latest attempt; once this gate is red,
# rerun the tests first and then the gate. Exits 1 when no such run passed, when
# GitHub started none within ten minutes, or when none answered in time.
#
#   ci/e2e-gate.sh <owner/repo> <sha> [minutes]
set -euo pipefail
repo="${1:?usage: e2e-gate.sh <owner/repo> <sha> [minutes]}" sha="${2:?}" minutes="${3:-340}"

# "success", "failed", "waiting" or "none" (no run on this commit).
verdict() {
  local run job state=failed runs
  runs=$(gh api "repos/$repo/actions/workflows/macos-native-proto.yml/runs?head_sha=$sha&per_page=20" \
    --jq '.workflow_runs[] | "\(.id) \(.status)"') || { echo waiting; return; }
  [ -n "$runs" ] || { echo none; return; }
  while read -r run status; do
    job=$(gh api "repos/$repo/actions/runs/$run/jobs?per_page=50" \
      --jq '.jobs[] | select(.name == "mac (full)" or .name == "mac (fast)") | .conclusion // "running"') || { state=waiting; continue; }
    [ "$job" = success ] && { echo success; return; }
    [ "$status" = completed ] || state=waiting
  done <<< "$runs"
  echo "$state"
}

for minute in $(seq "$minutes"); do
  answer=$(verdict)
  echo "$answer"
  case "$answer" in
    success) exit 0 ;;
    failed) echo "::error::the end-to-end pass is not green on $sha: no release"; exit 1 ;;
    none) [ "$minute" -lt 10 ] || { echo "::error::no test run started on $sha (does the push touch the app?): no release"; exit 1; } ;;
  esac
  sleep "${E2E_GATE_PAUSE:-60}"
done
echo "::error::no end-to-end result in time: no release"
exit 1
