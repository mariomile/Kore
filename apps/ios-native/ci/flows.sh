#!/bin/bash
# Runs KoreNativeUITests on the real app ci built (build/), over the made-up
# vaults, once per appearance. Screenshots land in shots/.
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
# runs on the Mac before a release. TourTests films the app for the overview
# and checks nothing.
own=" TourTests CloudSafetyFlowTests RankTests TauriMoveFlowTests XBookmarksTests/testSharedPostLands AgentsTests/testAgentsAndMemory "
# AnimationTests and TypeTableSpeedTests hold every motion to a 120 Hz frame,
# which only a Release build can meet: the workflow's `release` input, or the Mac's speed gate.
[ "${CONFIGURATION:=Debug}" = Release ] || own+="AnimationTests TypeTableSpeedTests "
# Flows written for a vault of their own: the classes that open bench/make-<name>-vault.py's.
# Every other class opens ci/make-vault.py's.
types="BackPlacementTests PinsTests PropertiesFoldTests ShowPillTests TypeEditorTests TypeLayoutsTests TypePageTests TypeTableGridTests TypeTableSpeedTests TypeTableTests"
search="SearchTests"
page="PageTests"
daily="DailyParityTests"
scroll="EditorParityTests EditorScrollTests"
vaults="types search page daily scroll"

# The flows asked for that open the $1 vault, as xcodebuild arguments; none when there are none.
selected() {
  local vault="$1" flow class home name; shift
  if [ "$1" = all ]; then
    [ "$vault" = ci ] || { printf -- '-only-testing:KoreNativeUITests/%s\n' ${!vault}; return; }
    echo -only-testing:KoreNativeUITests
    printf -- '-skip-testing:KoreNativeUITests/%s\n' $(for name in $vaults; do echo ${!name}; done)
    return
  fi
  for flow in "$@"; do
    class="${flow%%/*}" home=ci
    for name in $vaults; do
      case " ${!name} " in *" $class "*) home=$name ;; esac
    done
    [ "$home" = "$vault" ] || continue
    case "$own" in
      *" $class "* | *" $flow "*) echo "$flow does not run here" >&2 ;;
      *) echo "-only-testing:KoreNativeUITests/$flow" ;;
    esac
  done
}

mkdir -p shots
app=$(find build/Build/Products -name "Kore Native.app" -maxdepth 3 | head -1)
# The Kore Cloud AgentApprovalFlowTests talks to.
cloud=8791
python3 ci/flow-cloud.py $cloud &
cloudPID=$!
trap 'kill $cloudPID 2>/dev/null || true' EXIT
red=0
trace=/tmp/kore-live-page.txt
: > "$trace"
# Looks at the processes of a page that has not begun after three looks.
(
  seen=" "
  while sleep 1; do
    line=$(grep "begun false" "$trace" | tail -1 || true)
    page=$(cut -d' ' -f2 <<< "$line")
    looks=0; [ -z "$page" ] || looks=$(grep -c "$page beat, begun false" "$trace" || true)
    [ "$looks" -ge 5 ] || continue
    [ "$looks" -ge 10 ] && page+="late"
    case "$seen" in *" $page "*) continue ;; esac
    seen+="$page "
    out="stuck-$(tr -dc 'a-z0-9' <<< "$page").txt"
    { echo "$line"; date +%s; ps -Ao pid,ppid,state,%cpu,etime,comm | grep -E "WebKit|Kore Native|%CPU" || true; ps -Ao %cpu,comm -r | head -8 || true; } > "$out"
    web=$(sed -E 's/.* web ([0-9-]+) .*/\1/' <<< "$line") own=$(sed -E 's/.* app ([0-9]+).*/\1/' <<< "$line")
    for pid in $web $own; do [ "$pid" -gt 0 ] && sample "$pid" 3 10 -mayDie 2>/dev/null | head -c 26000 >> "$out" || true; done
  done
) &
watchPID=$!
trap 'kill $cloudPID $watchPID 2>/dev/null || true' EXIT
for scheme in $schemes; do
  for vault in ci $vaults; do
    only=$(selected "$vault" "$@")
    [ -n "$only" ] || continue
    for name in $own; do only+=" -skip-testing:KoreNativeUITests/$name"; done
    maker="bench/make-$vault-vault.py"; [ "$vault" != ci ] || maker=ci/make-vault.py
    # The daily vault draws its pictures with Pillow, which the runners don't carry.
    [ "$vault" != daily ] || python3 -c 'import PIL' 2>/dev/null || python3 -m pip install --quiet --user --break-system-packages pillow
    log="flows-$vault-$scheme.log"
    # A fresh phone and vault each time: what light writes, dark must not find.
    # A test cut short can leave a folder it had locked.
    [ ! -d ci-vault ] || chmod -R u+w ci-vault
    rm -rf ci-vault
    python3 "$maker" "$PWD/ci-vault"
    xcrun simctl uninstall "$DEVICE" app.kore.native.proto || true
    xcrun simctl keychain "$DEVICE" reset
    xcrun simctl install "$DEVICE" "$app"
    xcrun simctl privacy "$DEVICE" grant microphone app.kore.native.proto
    xcrun simctl ui "$DEVICE" appearance "$scheme"
    TEST_RUNNER_KORE_FIXTURES="$PWD/bench/connector-fixtures" TEST_RUNNER_KORE_FLOW_CLOUD="http://127.0.0.1:$cloud" \
    TEST_RUNNER_KORE_VAULT="$PWD/ci-vault" TEST_RUNNER_KORE_SHOTS="$PWD/shots" TEST_RUNNER_KORE_SCHEME=$scheme \
      xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNative -configuration "$CONFIGURATION" \
      -destination "id=$DEVICE" -derivedDataPath build $only 2>&1 \
      | tee "$log" | grep -E "error:|Test Case .* (passed|failed)|Executed|TEST EXECUTE (SUCCEEDED|FAILED)|\[motion\]" \
      | xcrun swift-demangle --simplified || true
    grep -q "TEST EXECUTE SUCCEEDED" "$log" && grep -qE "Executed [1-9]" "$log" || { echo "::error::flows red in $scheme on the $vault vault"; red=1; }
    echo "--- what each page flow waited for"
    awk '/Test Case .*LivePageFlowTests.* started/ {on=1} on {print substr($0, 1, 220)} /Test Case .*LivePageFlowTests.* (passed|failed)/ {on=0}' "$log" | grep -E "Test Case|t = " | tail -500 || true
    echo "--- the pages' own trace"
    tail -1500 "$trace" || true
    echo "--- samples of what never began"
    for one in stuck-*.txt; do [ ! -f "$one" ] || { echo "== $one"; head -c 60000 "$one"; }; done
  done
done
exit $red
