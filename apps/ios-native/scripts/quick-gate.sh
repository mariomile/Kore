#!/bin/sh
# The quick gate for Kore Native (bench/release-gate.md): about 30 minutes, so
# each batch of fixes can go to TestFlight on its own. The full release gate
# (release-gate.sh, with the perf budgets and every Settings page) runs once
# a day; testflight.sh takes a quick pass only within 24 hours of a full one
# on a commit this code grows from.
#
#   apps/ios-native/scripts/quick-gate.sh [simulator udid]
#
# 1. Tokens and the design-system ratchet.
# 2. Unit: the sync and save suites, the editor keys, and the tests of every
#    file changed since the last full pass (Foo.swift -> FooTests).
# 3. Screens, light and dark: Daily, the caret, long property values, a tap on
#    a bullet zooms into it. Then the editor's own flows, once (gate-flows.sh).
set -eu

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || { echo "no Xcode at $DEVELOPER_DIR: set DEVELOPER_DIR" >&2; exit 1; }
echo "toolchain: $(xcodebuild -version | tr '\n' ' ')"

here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
udid="${1:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}"
work="${TMPDIR:-/tmp}/kore-native-quick"
heavy="$repo/scripts/heavy"
rm -rf "$work"
mkdir -p "$work/shots"
. "$here/scripts/gate-flows.sh"

cd "$here"
[ -f build-gate.full ] || { echo "quick gate: no full pass recorded; run scripts/release-gate.sh" >&2; exit 1; }
read -r full at < build-gate.full
git merge-base --is-ancestor "$full" HEAD || { echo "quick gate: the last full pass ($full) is not under this commit" >&2; exit 1; }
[ $(( $(date +%s) - at )) -lt 86400 ] || { echo "quick gate: the last full pass is over 24 hours old; run scripts/release-gate.sh" >&2; exit 1; }

xcodegen -q
node "$here/scripts/gen-tokens.mjs" --check
"$here/scripts/ds-ratchet.sh"

unit="PairingFlowTests SyncSpeedTests SyncSafetyTests BackgroundSyncTests CloudFileSyncTests DeletionHoldTests NoteSaveTests SaveShapeTests EditorKeysTests NoteKeysEditorTests BlockZoomTests EditorStillnessTests FirstReadTests VaultIndexTests"
for f in $( { git diff --name-only "$full" -- KoreNative KoreShare KoreWidgets; git ls-files --others --exclude-standard -- KoreNative KoreShare KoreWidgets; } 2>/dev/null | grep '\.swift$'); do
  t="$(basename "$f" .swift)Tests"
  [ -f "KoreNativeTests/$t.swift" ] && case " $unit " in *" $t "*) ;; *) unit="$unit $t" ;; esac
done
only=""
for t in $unit; do only="$only -only-testing:KoreNativeTests/$t"; done
echo "quick gate: unit ($unit)"
fresh_light
# shellcheck disable=SC2086
"$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
  -derivedDataPath build-chk $only > "$work/unit.log" 2>&1 || { tail -40 "$work/unit.log"; echo "quick gate: unit tests FAILED ($work/unit.log)" >&2; exit 1; }
grep -E "Executed [0-9]+ tests" "$work/unit.log" | tail -1
grep -ho "\[sync-bench\].*" "$work/unit.log" | head -2

for scheme in light dark; do
  run_flows screens "$scheme" ci/make-vault.py -only-testing:KoreNativeUITests/DailyScreenTests \
    -only-testing:KoreNativeUITests/CaretTests/testATapInALongNoteKeepsItsPlace \
    -only-testing:KoreNativeUITests/BlockZoomFlowTests/testATapOnABulletOpensItAndASwipeReturns \
    -only-testing:KoreNativeUITests/PropertiesFoldTests/testWideValuesStayOnThePage
done
# shellcheck disable=SC2086
run_flows editor light ci/make-vault.py $editor_flows -only-testing:KoreNativeUITests/LongSelectionFlowTests -only-testing:KoreNativeUITests/LeavingAppFlowTests
xcrun simctl shutdown "$udid" 2>/dev/null || true

"$here/scripts/gate-stamp.sh" > "$here/build-quick.stamp"
echo "quick gate: green. Shots in $work/shots"
