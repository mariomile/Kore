#!/bin/bash
# Why some first taps are slow, on a Mac someone works on (about 25 minutes):
#
#   scripts/heavy apps/ios-native/ci/diag/taps.sh <simulator udid> [taps of each, 40]
#
# One build in a throwaway worktree. Results: <temporary folder>/kore-tap/taps.txt
set -euo pipefail
device=$1 count=${2:-40}
repo="$(cd "$(dirname "$0")/../../../.." && pwd)"
work="${TMPDIR:-/tmp}/kore-tap"
mkdir -p "$work"
trap 'git -C "$repo" worktree remove --force "$work/taps" 2> /dev/null || true' EXIT
git -C "$repo" worktree remove --force "$work/taps" 2> /dev/null || true
git -C "$repo" worktree add --quiet --detach "$work/taps" HEAD
cd "$work/taps/apps/ios-native"
python3 ci/diag/ticks.py .
xcodegen --quiet
xcodebuild -project KoreNative.xcodeproj -scheme KoreNative -configuration Release -destination "id=$device" \
  -derivedDataPath "$work/build-taps" CODE_SIGNING_ALLOWED=NO -quiet build
rm -rf "$work/vault" && mkdir "$work/vault"
python3 bench/make-bench-vault.py "$work/vault" > /dev/null
xcrun simctl boot "$device" 2> /dev/null || true
xcrun simctl bootstatus "$device" -b > /dev/null
python3 ci/diag/taps.py "$device" "$work/vault" "$work/build-taps/Build/Products/Release-iphonesimulator/Kore Native.app" "$count" 2>&1 | tee "$work/taps.txt"
