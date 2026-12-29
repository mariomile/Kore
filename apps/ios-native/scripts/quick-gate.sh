#!/bin/sh
# The quick gate for Kore Native (bench/release-gate.md), much shorter, so
# a small change can go to TestFlight on its own. Refused when the change since
# the last full pass (release-gate.sh, with the perf budgets and every Settings
# page) is no small one: scripts/native-lane.mjs decides, and small changes add
# up until they need the next full pass.
#
#   apps/ios-native/scripts/quick-gate.sh [simulator udid]
#
# 1. Tokens and the design-system ratchet.
# 2. Unit: every suite but the fuzzers.
# 3. Screens, light and dark: Daily, the caret, long property values, a tap on
#    a bullet zooms into it. Then the editor's own flows, once (gate-flows.sh),
#    and, on a Debug build, whose stand-in for Kore Cloud they need, sync and
#    the flows that show what changed.
# What the cloud passed on this commit is not run again (gate-stages.sh): its
# parts hold all of 2 and 3 but the last of them, some minutes of a Mac.
set -eu

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || { echo "no Xcode at $DEVELOPER_DIR: set DEVELOPER_DIR" >&2; exit 1; }
echo "toolchain: $(xcodebuild -version | tr '\n' ' ')"

here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
udid="${1:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}"
work="${TMPDIR:-/tmp}/kore-native-quick"
heavy="$repo/scripts/heavy"
. "$here/scripts/gate-flows.sh"
. "$here/scripts/gate-stages.sh"
# Its own run is always whole: the parts are the full gate's.
unset GATE_PART

cd "$here"
open_stages
[ -f build-gate.full ] || { echo "quick gate: no full pass recorded; run scripts/release-gate.sh" >&2; exit 1; }
read -r full _ < build-gate.full
git merge-base --is-ancestor "$full" HEAD || { echo "quick gate: the last full pass ($full) is not under this commit" >&2; exit 1; }
! git ls-files --others --exclude-standard -- . | grep '\.swift$' >&2 || { echo "quick gate: commit these new files first" >&2; exit 1; }
lane="$(cd "$repo" && node scripts/native-lane.mjs --green "$full" --name flows --tests apps/ios-native/KoreNativeUITests --smoke CloudKeepsFlowTests \
  --apart "EndToEndTests $("$here/ci/flows.sh" apart)" \
  --app "apps/ios-native/KoreNative apps/ios-native/KoreShare apps/ios-native/KoreWidgets apps/ios-native/project.yml skills")"
case "$lane" in *scope=fast*) ;; *) echo "quick gate: not a small change; run scripts/release-gate.sh" >&2; exit 1 ;; esac
shown="$(printf '%s\n' "$lane" | sed -n 's/^flows=//p')"

xcodegen -q
node "$here/scripts/gen-tokens.mjs" --check
"$here/scripts/ds-ratchet.sh"

if ! stage_green unit; then
  echo "quick gate: unit (every suite but the fuzzers)"
  fresh_light
  "$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
    -derivedDataPath build-chk -skip-testing:KoreNativeTests/EditorFuzzTests > "$work/unit.log" 2>&1 || { tail -40 "$work/unit.log"; echo "quick gate: unit tests FAILED ($work/unit.log)" >&2; exit 1; }
  grep -E "Executed [0-9]+ tests" "$work/unit.log" | tail -1
  grep -ho "\[sync-bench\].*" "$work/unit.log" | head -2
  end_stage unit
fi

for scheme in light dark; do
  stage_green "screens $scheme" && continue
  run_flows screens "$scheme" -only-testing:KoreNativeUITests/DailyScreenTests \
    -only-testing:KoreNativeUITests/CaretTests/testATapInALongNoteKeepsItsPlace \
    -only-testing:KoreNativeUITests/BlockZoomFlowTests/testATapOnABulletOpensItAndASwipeReturns \
    -only-testing:KoreNativeUITests/PropertiesFoldTests/testWideValuesStayOnThePage
  end_stage "screens $scheme"
done
if ! stage_green editor; then
  # shellcheck disable=SC2086
  run_flows editor light $editor_flows -only-testing:KoreNativeUITests/LongSelectionFlowTests -only-testing:KoreNativeUITests/LeavingAppFlowTests
  end_stage editor
fi
echo "quick gate: sync and what shows the change ($shown)"
"$heavy" xcodebuild build-for-testing -project KoreNative.xcodeproj -scheme KoreNative -destination "id=$udid" \
  -derivedDataPath build-flows -configuration Debug > "$work/build-flows.log" 2>&1 \
  || { grep "error:" "$work/build-flows.log" | sort -u | head -20; echo "quick gate: build FAILED ($work/build-flows.log)" >&2; exit 1; }
xcrun simctl bootstatus "$udid" -b > /dev/null
# shellcheck disable=SC2086
DEVICE="$udid" BUILD=build-flows "$heavy" ci/flows.sh light $shown > "$work/shown.log" 2>&1 \
  || { grep -E "error:|failed" "$work/shown.log" | head -30; echo "quick gate: flows FAILED ($work/shown.log)" >&2; exit 1; }
xcrun simctl shutdown "$udid" 2>/dev/null || true

"$here/scripts/gate-stamp.sh" > "$here/build-quick.stamp"
close_stages
echo "quick gate: green. Shots in $work/shots"
