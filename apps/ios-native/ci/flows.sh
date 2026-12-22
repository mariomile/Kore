#!/bin/bash
# Runs KoreNativeUITests on the real app ci built (build/), over the made-up
# vault, once per appearance. Screenshots land in shots/.
#
# `all` leaves out TourTests: it films the app for the overview and checks nothing.
#
#   ci/flows.sh "light dark" all | ci/flows.sh light <Class or Class/testName>...
set -euo pipefail
cd "$(dirname "$0")/.."
schemes="$1"; shift
# Flows that need more than a fresh vault run in their own workflow:
# CloudSafetyFlowTests (native-sync-safety.yml, it empties the vault it is
# given), RankTests (native-search.yml), TauriMoveFlowTests
# (ios-native-handoff.yml, it reads what TauriMoveSeed leaves),
# testSharedPostLands (ios-native-share.yml, the share sheet saves its post).
# testAgentsAndMemory needs a vault with a memory (bench/add-memory.py): it
# runs on the Mac before a release.
own=" CloudSafetyFlowTests RankTests TauriMoveFlowTests XBookmarksTests/testSharedPostLands AgentsTests/testAgentsAndMemory "
# AnimationTests holds every motion to a 120 Hz frame, which only a Release
# build can meet: the workflow's `release` input, or the Mac's speed gate.
[ "${CONFIGURATION:=Debug}" = Release ] || own+="AnimationTests "
only=()
if [ "$1" = all ]; then
  only+=(-only-testing:KoreNativeUITests -skip-testing:KoreNativeUITests/TourTests)
else
  for name in "$@"; do
    case "$own" in
      *" ${name%%/*} "* | *" $name "*) echo "$name does not run here" ;;
      *) only+=("-only-testing:KoreNativeUITests/$name") ;;
    esac
  done
  [ ${#only[@]} -gt 0 ] || exit 0
fi
for name in $own; do only+=("-skip-testing:KoreNativeUITests/$name"); done
mkdir -p shots
app=$(find build/Build/Products -name "Kore Native.app" -maxdepth 3 | head -1)
# The Kore Cloud AgentApprovalFlowTests talks to.
cloud=8791
python3 ci/flow-cloud.py $cloud &
cloudPID=$!
trap 'kill $cloudPID 2>/dev/null || true' EXIT
red=0
for scheme in $schemes; do
  # A fresh phone and vault each time: what light writes, dark must not find.
  rm -rf ci-vault
  python3 ci/make-vault.py "$PWD/ci-vault"
  xcrun simctl uninstall "$DEVICE" app.kore.native.proto || true
  xcrun simctl keychain "$DEVICE" reset
  xcrun simctl install "$DEVICE" "$app"
  xcrun simctl privacy "$DEVICE" grant microphone app.kore.native.proto
  xcrun simctl ui "$DEVICE" appearance "$scheme"
  TEST_RUNNER_KORE_FIXTURES="$PWD/bench/connector-fixtures" TEST_RUNNER_KORE_FLOW_CLOUD="http://127.0.0.1:$cloud" \
  TEST_RUNNER_KORE_VAULT="$PWD/ci-vault" TEST_RUNNER_KORE_SHOTS="$PWD/shots" TEST_RUNNER_KORE_SCHEME=$scheme \
    xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNative -configuration "$CONFIGURATION" \
    -destination "id=$DEVICE" -derivedDataPath build "${only[@]}" 2>&1 \
    | tee "flows-$scheme.log" | grep -E "error:|Test Case .* (passed|failed)|Executed|TEST EXECUTE (SUCCEEDED|FAILED)|\[motion\]" \
    | xcrun swift-demangle --simplified || true
  grep -q "TEST EXECUTE SUCCEEDED" "flows-$scheme.log" && grep -qE "Executed [1-9]" "flows-$scheme.log" || { echo "::error::flows red in $scheme"; red=1; }
done
exit $red
