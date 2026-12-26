#!/bin/bash
# Starts the long Native runs on the head of the Native owner branch, once per
# commit: a branch nobody pushed to since its last nightly is left alone.
# Run every night by .github/workflows/native-nightly.yml.
set -euo pipefail
: "${GITHUB_REPOSITORY:?}"

# start <workflow file> <branch> [input=value]
start() {
  local head nights
  head=$(gh api "repos/$GITHUB_REPOSITORY/commits/$2" --jq .sha)
  nights=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$1/runs?head_sha=$head&event=workflow_dispatch&status=completed" \
    --jq '[.workflow_runs[] | select(.actor.login == "github-actions[bot]") | select(.conclusion == "success" or .conclusion == "failure")] | length')
  if [ "$nights" -gt 0 ]; then echo "$1: ${head:0:9} already had its night"; return; fi
  gh api -X POST "repos/$GITHUB_REPOSITORY/actions/workflows/$1/dispatches" -f ref="$2" ${3:+-f "inputs[${3%%=*}]=${3#*=}"}
  echo "$1: started on ${head:0:9}"
}

start macos-native-bench.yml claude/project-thread-8mb9ds
start ios-native-proto.yml claude/project-thread-8mb9ds full=true
