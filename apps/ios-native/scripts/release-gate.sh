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
#    zoom into a block opens it on a long day, and a swipe returns.
# 3. Perf: no median over its budget in bench/perf-budgets.json
#    (scripts/perf-gate.sh, bench/instant.md).
# A pass writes a stamp of the code it checked; any change after it voids it.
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
rm -rf "$work"
mkdir -p "$work/shots"

cd "$here"
xcodegen -q
# The design system: tokens fresh from the CSS, raw sizes never above the baseline.
node "$here/scripts/gen-tokens.mjs" --check
"$here/scripts/ds-ratchet.sh"

echo "gate: unit (every suite)"
"$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
  -derivedDataPath build-chk -skip-testing:KoreNativeTests/EditorFuzzTests > "$work/unit.log" 2>&1 || { tail -40 "$work/unit.log"; echo "gate: unit tests FAILED ($work/unit.log)" >&2; exit 1; }
grep -E "Executed [0-9]+ tests" "$work/unit.log" | tail -1
grep -ho "\[sync-bench\].*" "$work/unit.log" | head -1

# Two thousand hosted editors wear a process out: a process for each half.
for half in testRandomEditSequences testRandomEditSequencesSecondHalf; do
  echo "gate: editor fuzz ($half)"
  "$heavy" xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
    -derivedDataPath build-chk "-only-testing:KoreNativeTests/EditorFuzzTests/$half" > "$work/fuzz-$half.log" 2>&1 \
    || { grep "error:" "$work/fuzz-$half.log" | head -5 | cut -c1-600; echo "gate: editor fuzz FAILED ($work/fuzz-$half.log)" >&2; exit 1; }
  grep -E "Executed [1-9][0-9]* test" "$work/fuzz-$half.log" | tail -1 | grep . || { echo "gate: editor fuzz ran no test ($work/fuzz-$half.log)" >&2; exit 1; }
done

python3 "$here/ci/make-vault.py" "$work/vault" > /dev/null
# A fresh app: a demo or a test run can leave a made-up Kore Cloud connection
# in the simulator's keychain, and Settings then shows other pages.
xcrun simctl bootstatus "$udid" -b > /dev/null
xcrun simctl uninstall "$udid" app.kore.native.proto
xcrun simctl keychain "$udid" reset
# The Release app, the one that goes to TestFlight.
for scheme in light dark; do
  echo "gate: screens ($scheme)"
  TEST_RUNNER_KORE_VAULT="$work/vault" TEST_RUNNER_KORE_SHOTS="$work/shots" TEST_RUNNER_KORE_SCHEME="$scheme" \
    "$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNative -destination "id=$udid" \
    -derivedDataPath build-ui -configuration Release -only-testing:KoreNativeUITests/ReachTests -only-testing:KoreNativeUITests/DailyScreenTests \
    -only-testing:KoreNativeUITests/KeptNotesTests -only-testing:KoreNativeUITests/BlockZoomFlowTests \
    -only-testing:KoreNativeUITests/LongSelectionFlowTests -only-testing:KoreNativeUITests/NestedNumbersFlowTests \
    -only-testing:KoreNativeUITests/SelectionTests/testASwipeOnADaySelectsWithTheKeyboardDown \
    -only-testing:KoreNativeUITests/SelectionTests/testASwipeOnALongDaySelectsWhileTyping \
    -only-testing:KoreNativeUITests/CaretTests/testATapPlacesTheCaretOnce \
    -only-testing:KoreNativeUITests/CaretTests/testATapInALongNoteKeepsItsPlace \
    -only-testing:KoreNativeUITests/PropertiesFoldTests/testWideValuesStayOnThePage > "$work/screens-$scheme.log" 2>&1 \
    || { grep -E "error|XCTAssert|failed" "$work/screens-$scheme.log" | tail -30; echo "gate: screens $scheme FAILED ($work/screens-$scheme.log)" >&2; exit 1; }
  grep -q "Executed 25 tests, with 0 failures" "$work/screens-$scheme.log" || { echo "gate: screens $scheme did not run the 25 tests" >&2; exit 1; }
done
# 3. Perf: the "Tutto istantaneo" budgets (bench/instant.md): a Release
#    build (build-perf, incremental) on the synthetic 5k vault.
echo "gate: perf budgets (bench/perf-budgets.json)"
"$heavy" "$here/scripts/perf-gate.sh" "$udid" > "$work/perf.log" 2>&1 \
  || { tail -30 "$work/perf.log"; echo "gate: perf FAILED ($work/perf.log)" >&2; exit 1; }
grep -E "^\||perf: green" "$work/perf.log"
# This build is what the next one is measured beside when the Mac is slow.
rm -rf "$here/build-previous" && mkdir "$here/build-previous"
cp -Rp "$here/build-perf/Build/Products/Release-iphonesimulator/Kore Native.app" "$here/build-previous/"
xcrun simctl shutdown "$udid" 2>/dev/null || true

"$here/scripts/gate-stamp.sh" > "$here/build-gate.stamp"
# What a quick gate leans on for the next 24 hours (scripts/quick-gate.sh).
echo "$(git rev-parse HEAD) $(date +%s)" > "$here/build-gate.full"
echo "gate: green. Shots in $work/shots"
