#!/bin/bash
# Prints the commits a push may owe its tests since, best first: the last one
# a push run of <workflow file> passed on, so the pushes that waited and were
# replaced count too, then the push's old head. native-ci-plan.mjs takes the
# first that is still under HEAD. Nothing for a run started by hand, which
# owes its branch's changes.
#
#   GITHUB_EVENT_NAME=push BEFORE=<the push's old head> scripts/native-ci-since.sh ios-native-proto.yml
set -euo pipefail
: "${GITHUB_REPOSITORY:?}" "${GITHUB_REF_NAME:?}"
[ "${GITHUB_EVENT_NAME:?}" = push ] || exit 0
green=$(gh api "repos/$GITHUB_REPOSITORY/actions/workflows/$1/runs?branch=$GITHUB_REF_NAME&event=push&status=success&per_page=1" \
  --jq '.workflow_runs[0].head_sha // ""')
echo "$green ${BEFORE:?}"
