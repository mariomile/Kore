#!/bin/sh
# The end-to-end gate for Kore Native: the Release build, signed with what
# TestFlight builds hold (scripts/app-group.entitlements), used as a person
# does on a made-up vault, in light and then dark (EndToEndTests). It reads
# the real web (example.com, one X post). testflight.sh refuses to upload
# until it passed on exactly the code it would ship.
#
#   apps/ios-native/scripts/e2e-gate.sh [simulator udid]
#
# Stopped or red, it goes on from its green look on the same code
# (gate-stages.sh). E2E_ONLY tries some flows alone, apart.
# Ends with a pass or fail table, also in $work/table.md.
set -eu

export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || { echo "no Xcode at $DEVELOPER_DIR: set DEVELOPER_DIR" >&2; exit 1; }
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
udid="${1:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}"
id=app.kore.native.proto
work="${TMPDIR:-/tmp}/kore-native-e2e${E2E_ONLY:+-try}"
. "$here/scripts/gate-stages.sh"

cd "$here"
open_stages
rm -f build-e2e.stamp
xcodegen -q
echo "e2e: Release build"
"$repo/scripts/heavy" xcodebuild build-for-testing -project KoreNative.xcodeproj -scheme KoreNative -destination "id=$udid" \
  -derivedDataPath build-ui -configuration Release CODE_SIGN_ENTITLEMENTS="$here/scripts/app-group.entitlements" > "$work/build.log" 2>&1 \
  || { grep -E "error:" "$work/build.log" | sort -u | head -20; echo "e2e: build FAILED ($work/build.log)" >&2; exit 1; }

xcrun simctl bootstatus "$udid" -b > /dev/null
red=0
for scheme in light dark; do
  [ -z "${E2E_ONLY:-}" ] && stage_green "$scheme" && continue
  echo "e2e: $scheme"
  xcrun simctl uninstall "$udid" "$id"
  xcrun simctl keychain "$udid" reset
  xcrun simctl ui "$udid" appearance "$scheme"
  xcrun simctl install "$udid" "build-ui/Build/Products/Release-iphonesimulator/Kore Native.app"
  xcrun simctl privacy "$udid" grant microphone "$id"
  # shellcheck disable=SC2086
  TEST_RUNNER_KORE_SHOTS="$work/shots" TEST_RUNNER_KORE_SCHEME="$scheme" \
    "$repo/scripts/heavy" xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNative -destination "id=$udid" \
    -derivedDataPath build-ui -configuration Release ${E2E_ONLY:--only-testing:KoreNativeUITests/EndToEndTests} > "$work/$scheme.log" 2>&1 \
    && { [ -n "${E2E_ONLY:-}" ] || end_stage "$scheme"; } || red=1
done
xcrun simctl ui "$udid" appearance light
xcrun simctl shutdown "$udid" 2>/dev/null || true

python3 - "$work" KoreNativeUITests/EndToEndTests.swift > "$work/table.md" <<'P' || red=1
import re, sys
work, source = sys.argv[1:]
names = re.findall(r"func (test\d\d\w+)\(", open(source).read())
runs = {s: dict(re.findall(r"Test Case '-\[KoreNativeUITests\.EndToEndTests (\w+)\]' (passed|failed)", open(f"{work}/{s}.log", errors="replace").read())) for s in ("light", "dark")}
print("| Flow | Light | Dark |\n|---|---|---|")
ok = True
for name in names:
    words = re.sub(r"(?<=[a-z])(?=[A-Z])|(?<=[A-Z])(?=[A-Z][a-z])", " ", name[6:]).capitalize()
    cells = [runs[s].get(name, "not run") for s in ("light", "dark")]
    ok &= cells == ["passed"] * 2
    print(f"| {words} | {cells[0]} | {cells[1]} |")
sys.exit(not ok)
P
cat "$work/table.md"
if [ $red -ne 0 ]; then
  grep -hE "error: -\[" "$work"/light.log "$work"/dark.log | sed 's/^.*error: -/-/' | cut -c1-260
  echo "e2e: FAILED ($work)" >&2
  exit 1
fi
"$here/scripts/gate-stamp.sh" > "$here/build-e2e.stamp"
close_stages
echo "e2e: green. Shots in $work/shots"
