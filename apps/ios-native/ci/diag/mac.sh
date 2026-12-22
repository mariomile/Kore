#!/bin/bash
# The tap and launch measure on a Mac someone works on, before and after the
# keyboard bar's fix, in turns on one simulator:
#
#   scripts/heavy apps/ios-native/ci/diag/mac.sh <simulator udid> [rounds]
#
# Builds both in throwaway worktrees, prints every sample, and removes the
# worktrees. Results: <temporary folder>/kore-tap/result.txt and the samples.
set -euo pipefail
device=$1 rounds=${2:-20}
repo="$(cd "$(dirname "$0")/../../../.." && pwd)"
work="${TMPDIR:-/tmp}/kore-tap"
fix=$(git -C "$repo" log -1 --format=%H --grep='no longer waits for the keyboard bar')
[ -n "$fix" ] || { echo "no commit with the fix here" >&2; exit 1; }
mkdir -p "$work"
export RUNNER_TEMP="$work"
trap 'for name in before after; do git -C "$repo" worktree remove --force "$work/$name" 2> /dev/null || true; done' EXIT

for name in before after; do
  git -C "$repo" worktree remove --force "$work/$name" 2> /dev/null || true
  git -C "$repo" worktree add --quiet --detach "$work/$name" HEAD
  if [ $name = before ]; then git -C "$repo" show "$fix" -- apps/ios-native/KoreNative | git -C "$work/$name" apply -R; fi
  cd "$work/$name/apps/ios-native"
  python3 ci/diag/ticks.py .
  xcodegen --quiet
  xcodebuild -project KoreNative.xcodeproj -scheme KoreNative -configuration Release -destination "id=$device" \
    -derivedDataPath "$work/build-$name" CODE_SIGNING_ALLOWED=NO -quiet build
done
rm -rf "$work/vault" && mkdir "$work/vault"
python3 bench/make-bench-vault.py "$work/vault" > /dev/null
xcrun simctl boot "$device" 2> /dev/null || true
xcrun simctl bootstatus "$device" -b > /dev/null
app="Build/Products/Release-iphonesimulator/Kore Native.app"
python3 ci/diag/turns.py "$device" "$work/vault" "$rounds" before="$work/build-before/$app" after="$work/build-after/$app" 2>&1 | tee "$work/result.txt"
