#!/bin/sh
# The release gate for Kore Native (bench/release-gate.md). testflight.sh
# refuses to upload until this passed on exactly the code it would ship.
#
#   apps/ios-native/scripts/release-gate.sh [simulator udid]
#
# 1. Unit: the pairing flow on a fake Kore Cloud (link exactly as Tauri's Add
#    iPhone makes it, connected, first pull, disconnect, gone from /devices),
#    the sync suites, the editor suites, the fuzzers and every other suite.
# 2. UI, in light and then dark: every Settings page and the pages it pushes
#    scroll to their last row, clear of the tab bar, and it takes a tap. Daily:
#    a long saved post scrolls to its end with "On this day" under its card,
#    the dots under the days are whole, swipes land on the day beside, a tap
#    places the caret once, long property values stay on the page. Every way to
#    zoom into a block opens it on a long day, and a swipe returns. Then the
#    editor's own flows, once: selecting, the caret, holds, swipes and drags.
# 3. Perf: no median over its budget in bench/perf-budgets.json
#    (scripts/perf-gate.sh, bench/instant.md).
# A pass writes a stamp of the code it checked; any change after it voids it.
# Stopped or red, it goes on from its green stages on the same code, and takes
# as done what the cloud passed on this commit (gate-stages.sh). So only the
# speed needs a quiet Mac, and it need not wait for the cloud:
#   GATE_PART=speed apps/ios-native/scripts/release-gate.sh
# then, once the cloud is green, the same without a part writes the stamp.
set -eu

# One toolchain for every run (macos-app-skills build): the Xcode in
# /Applications unless DEVELOPER_DIR names another, checked before any work,
# and logged so a result says which Xcode made it.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || { echo "no Xcode at $DEVELOPER_DIR: set DEVELOPER_DIR" >&2; exit 1; }
echo "toolchain: $(xcodebuild -version | tr '\n' ' ')"

here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
udid="${1:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}"
work="${TMPDIR:-/tmp}/kore-native-gate"
heavy="$repo/scripts/heavy"
. "$here/scripts/gate-flows.sh"
. "$here/scripts/gate-stages.sh"

cd "$here"
open_stages
# Until this ends green no quick gate may count from an older pass.
rm -f "$here/build-gate.full"
xcodegen -q
# The design system: tokens fresh from the CSS, raw sizes never above the baseline.
node "$here/scripts/gen-tokens.mjs" --check
"$here/scripts/ds-ratchet.sh"

if ! stage_green unit; then
  echo "gate: unit (every suite)"
  fresh_light
  "$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
    -derivedDataPath build-chk -skip-testing:KoreNativeTests/EditorFuzzTests > "$work/unit.log" 2>&1 || { tail -40 "$work/unit.log"; echo "gate: unit tests FAILED ($work/unit.log)" >&2; exit 1; }
  grep -E "Executed [0-9]+ tests" "$work/unit.log" | tail -1
  grep -ho "\[sync-bench\].*" "$work/unit.log" | head -1
  end_stage unit
fi

# Two thousand hosted editors wear a process out: a process for each half.
for half in testRandomEditSequences testRandomEditSequencesSecondHalf; do
  stage_green "$half" && continue
  # A gate that goes on after a restart finds its simulator off.
  xcrun simctl bootstatus "$udid" -b > /dev/null
  echo "gate: editor fuzz ($half)"
  "$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
    -derivedDataPath build-chk "-only-testing:KoreNativeTests/EditorFuzzTests/$half" > "$work/fuzz-$half.log" 2>&1 \
    || { grep "error:" "$work/fuzz-$half.log" | head -5 | cut -c1-600; echo "gate: editor fuzz FAILED ($work/fuzz-$half.log)" >&2; exit 1; }
  grep -E "Executed [1-9][0-9]* test" "$work/fuzz-$half.log" | tail -1 | grep . || { echo "gate: editor fuzz ran no test ($work/fuzz-$half.log)" >&2; exit 1; }
  end_stage "$half"
done

for scheme in light dark; do
  stage_green "screens $scheme" && continue
  run_flows screens "$scheme" -only-testing:KoreNativeUITests/ReachTests -only-testing:KoreNativeUITests/DailyScreenTests \
    -only-testing:KoreNativeUITests/KeptNotesTests -only-testing:KoreNativeUITests/BlockZoomFlowTests \
    -only-testing:KoreNativeUITests/LongSelectionFlowTests -only-testing:KoreNativeUITests/LeavingAppFlowTests -only-testing:KoreNativeUITests/NestedNumbersFlowTests -only-testing:KoreNativeUITests/NestedTitlesFlowTests \
    -only-testing:KoreNativeUITests/SelectionTests/testASwipeOnADaySelectsWithTheKeyboardDown \
    -only-testing:KoreNativeUITests/SelectionTests/testASwipeOnALongDaySelectsWhileTyping \
    -only-testing:KoreNativeUITests/CaretTests/testATapPlacesTheCaretOnce \
    -only-testing:KoreNativeUITests/CaretTests/testATapInALongNoteKeepsItsPlace \
    -only-testing:KoreNativeUITests/TabBarFlowTests/testTheNotesHomeShowsNotesAsCards \
    -only-testing:KoreNativeUITests/PropertiesFoldTests/testWideValuesStayOnThePage
  end_stage "screens $scheme"
done
if ! stage_green editor; then
  # shellcheck disable=SC2086
  run_flows editor light $editor_flows
  end_stage editor
fi
# 3. Perf: the "Tutto istantaneo" budgets (bench/instant.md): a Release
#    build (build-perf, incremental) on the synthetic 5k vault.
if ! stage_green perf; then
  echo "gate: perf budgets (bench/perf-budgets.json)"
  "$heavy" "$here/scripts/perf-gate.sh" "$udid" > "$work/perf.log" 2>&1 \
    || { tail -30 "$work/perf.log"; echo "gate: perf FAILED ($work/perf.log)" >&2; exit 1; }
  grep -E "^\||perf: green" "$work/perf.log"
  end_stage perf
fi
xcrun simctl shutdown "$udid" 2>/dev/null || true
[ -z "${GATE_PART:-}" ] || { echo "gate: part $GATE_PART green"; exit 0; }

# This build is what the next one is measured beside when the Mac is slow.
rm -rf "$here/build-previous" && mkdir "$here/build-previous"
cp -Rp "$here/build-perf/Build/Products/Release-iphonesimulator/Kore Native.app" "$here/build-previous/"

close_stages "$here/build-gate.stamp"
# What a quick gate counts a small change from (scripts/quick-gate.sh).
git rev-parse HEAD > "$here/build-gate.full"
echo "gate: green. Shots in $work/shots"
