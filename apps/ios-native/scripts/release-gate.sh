#!/bin/sh
# The release gate for Kore Native (bench/release-gate.md). testflight.sh
# refuses to upload until this passed on exactly the code it would ship.
#
#   apps/ios-native/scripts/release-gate.sh [simulator udid]
#
# 1. Unit: the pairing flow on a fake Kore Cloud (link exactly as Tauri's Add
#    iPhone makes it, connected, first pull, disconnect, gone from /devices),
#    the sync suites, the editor suites and the fuzzers.
# 2. UI, in light and then dark: every Settings page and the pages it pushes
#    scroll to their last row, clear of the tab bar, and it takes a tap.
# A pass writes a stamp of the code it checked; any change after it voids it.
set -eu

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

unit="PairingFlowTests MoveSyncTests SyncSafetyTests BackgroundSyncTests CloudFileSyncTests VaultSwitchSyncTests DeletionHoldTests SyncRowTests EditorKeysTests EditorUIRowsATests EditorUIRowsBTests EditorIMETests CollectionFenceTests EditorContentTests EditorFuzzTests FuzzShrinkTests NoteSaveTests GitHubConflictNameTests TableEditTests CodeHighlightTests CodeHighlightStylerTests ContactSuggestionsTests MediaEmbedsTests ChatReplyPartsTests SharedPageTests ConflictMarkersTests AgentActivityTests EditorParityTests EditorParity2Tests ShellParityTests TagToolsTests ChatFilesTests DateSuggestionsTests BlockSelectionTests"
only=""
for t in $unit; do only="$only -only-testing:KoreNativeTests/$t"; done
echo "gate: unit ($unit)"
# shellcheck disable=SC2086
"$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$udid" \
  -derivedDataPath build-chk $only > "$work/unit.log" 2>&1 || { tail -40 "$work/unit.log"; echo "gate: unit tests FAILED ($work/unit.log)" >&2; exit 1; }
grep -E "Executed [0-9]+ tests" "$work/unit.log" | tail -1

python3 "$here/ci/make-vault.py" "$work/vault" > /dev/null
for scheme in light dark; do
  echo "gate: settings reach ($scheme)"
  TEST_RUNNER_KORE_VAULT="$work/vault" TEST_RUNNER_KORE_SHOTS="$work/shots" TEST_RUNNER_KORE_SCHEME="$scheme" \
    "$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNative -destination "id=$udid" \
    -derivedDataPath build-ui -only-testing:KoreNativeUITests/ReachTests > "$work/reach-$scheme.log" 2>&1 \
    || { grep -E "error|XCTAssert|failed" "$work/reach-$scheme.log" | tail -30; echo "gate: settings reach $scheme FAILED ($work/reach-$scheme.log)" >&2; exit 1; }
  grep -q "Executed 1 test, with 0 failures" "$work/reach-$scheme.log" || { echo "gate: settings reach $scheme ran no test" >&2; exit 1; }
done
xcrun simctl shutdown "$udid" 2>/dev/null || true

"$here/scripts/gate-stamp.sh" > "$here/build-gate.stamp"
echo "gate: green. Shots in $work/shots"
