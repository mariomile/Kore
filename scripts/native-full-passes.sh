#!/bin/bash
# Saves the verdicts of the latest full passes under HEAD, green, red or cut
# short, one <sha>.log each: what native-lane.mjs counts a change from. HEAD's
# own counts too, so a red pass started again goes on from what it proved. The
# Macs that shared a pass, one job each, are one log.
#
#   GITHUB_REPOSITORY=<owner/repo> scripts/native-full-passes.sh <workflow file> <job name pattern> <folder> [how many]
set -euo pipefail
: "${GITHUB_REPOSITORY:?}"
workflow="${1:?}" job="${2:?}" folder="${3:?}" most="${4:-4}"
mkdir -p "$folder"

# From some version on, gh prints a log, which holds colours, only when told to.
raw=()
if [[ $(gh api --help) == *--allow-escape-sequences* ]]; then raw=(--allow-escape-sequences); fi

# What a job said of each test. One cut at its own limit has no log: nothing it
# did is known. Any other refusal stops here, for no pass found means a full one.
verdicts_of() {
  local said why
  why=$(mktemp)
  if said=$(gh api ${raw[@]+"${raw[@]}"} "repos/$GITHUB_REPOSITORY/actions/jobs/$1/logs" 2> "$why"); then
    grep "Test Case '" <<< "$said" || true
  elif ! grep -qE 'HTTP (404|410)' "$why"; then
    cat "$why" >&2
    return 1
  fi
}

saved=0
for page in 1 2 3; do
  runs=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$workflow/runs?status=completed&per_page=100&page=$page" \
    --jq '.workflow_runs[] | "\(.id) \(.head_sha)"')
  while read -r run sha; do
    [ "$saved" -lt "$most" ] || break 2
    [ -n "$run" ] && git merge-base --is-ancestor "$sha" HEAD 2>/dev/null || continue
    ids=$(gh api "repos/$GITHUB_REPOSITORY/actions/runs/$run/jobs?filter=all&per_page=100" \
      --jq ".jobs[] | select((.name | test(\"$job\")) and .conclusion != \"skipped\") | .id" | sort -rn)
    for id in $ids; do
      log=$(verdicts_of "$id")
      [ -n "$log" ] || continue
      [ -f "$folder/$sha.log" ] && log+=$'\n'$(cat "$folder/$sha.log") || saved=$((saved + 1))
      # Newest last: on each test the last word counts.
      printf '%s\n' "$log" > "$folder/$sha.log"
    done
  done <<< "$runs"
done
echo "$saved full passes under HEAD" >&2
