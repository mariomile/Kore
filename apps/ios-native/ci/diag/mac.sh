#!/bin/bash
# The tap, opening and launch measure on a Mac someone works on, with and
# without some of this branch's commits, in turns on one simulator:
#
#   scripts/heavy apps/ios-native/ci/diag/mac.sh <simulator udid> [rounds] [commit...]
#
# "before" is HEAD without the commits named, newest first; none named, it is
# without this branch's speed work, but for the keyboard bar, measured already,
# and d371b3d5, landed again on top of the owner's title room.
# Builds both in throwaway worktrees, prints every sample, and removes the
# worktrees. Results: <temporary folder>/kore-tap/result.txt and the samples.
set -euo pipefail
device=$1 rounds=${2:-20}
repo="$(cd "$(dirname "$0")/../../../.." && pwd)"
work="${TMPDIR:-/tmp}/kore-tap"
shift $(($# < 2 ? $# : 2))
out=("$@")
if [ ${#out[@]} = 0 ]; then
  base=$(git -C "$repo" merge-base HEAD origin/claude/project-thread-8mb9ds)
  while read -r commit; do out+=("$commit"); done < <(git -C "$repo" log --full-history --no-merges --author=Claude --grep='^fix(ios-native)' --format='%H %s' "$base..HEAD" -- apps/ios-native/KoreNative | grep -v -e 'keyboard bar' -e '^d371b3d5' | cut -d' ' -f1)
fi
echo "measuring:"; for commit in "${out[@]}"; do git -C "$repo" log -1 --format='  %h %s' "$commit"; done
mkdir -p "$work"
export RUNNER_TEMP="$work"
trap 'for name in before after; do git -C "$repo" worktree remove --force "$work/$name" 2> /dev/null || true; done' EXIT

for name in before after; do
  git -C "$repo" worktree remove --force "$work/$name" 2> /dev/null || true
  git -C "$repo" worktree add --quiet --detach "$work/$name" HEAD
  if [ $name = before ]; then 
    for commit in "${out[@]}"; do git -C "$repo" show "$commit" -- apps/ios-native/KoreNative | git -C "$work/$name" apply -R --3way; done
  fi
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
