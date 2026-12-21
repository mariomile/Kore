#!/bin/bash
# Waits until every end-to-end flow has passed on a commit: a green "mac (full)"
# job of macos-native-proto.yml on that exact sha. A scoped run (a feature
# branch's smoke flows) never opens it. Each run answers with its latest
# attempt, so a rerun of a flaky pass counts. Exits 1 when a full run failed, or when
# nothing answered in time.
#
#   ci/e2e-gate.sh <owner/repo> <sha> [minutes]
set -euo pipefail
repo="${1:?usage: e2e-gate.sh <owner/repo> <sha> [minutes]}" sha="${2:?}" minutes="${3:-340}"

# "success", "failed" or "waiting", from the newest run that owes the full pass.
verdict() {
  local run job state=failed runs
  runs=$(gh api "repos/$repo/actions/workflows/macos-native-proto.yml/runs?head_sha=$sha&per_page=20" \
    --jq '.workflow_runs[] | "\(.id) \(.status)"') || { echo waiting; return; }
  [ -n "$runs" ] || { echo waiting; return; }
  while read -r run status; do
    job=$(gh api "repos/$repo/actions/runs/$run/jobs?per_page=50" \
      --jq '.jobs[] | select(.name == "mac (full)") | .conclusion // "running"') || job=running
    [ "$job" = success ] && { echo success; return; }
    [ "$status" = completed ] || state=waiting
  done <<< "$runs"
  echo "$state"
}

for _ in $(seq "$minutes"); do
  answer=$(verdict)
  echo "$answer"
  case "$answer" in
    success) exit 0 ;;
    failed) echo "::error::the full end-to-end pass is not green on $sha: no release"; exit 1 ;;
  esac
  sleep "${E2E_GATE_PAUSE:-60}"
done
echo "::error::no end-to-end result in time: no release"
exit 1
