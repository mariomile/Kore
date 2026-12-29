#!/bin/bash
# Runs KoreNativeUITests on the real app ci built ($BUILD, or build/), over the made-up
# vaults, once per appearance. Screenshots land in shots/.
#
#   ci/flows.sh "light dark" all | ci/flows.sh light <Class or Class/testName>...
#   ci/flows.sh apart   # prints the flows that never run here
set -euo pipefail
cd "$(dirname "$0")/.."
schemes="$1"; shift
build="${BUILD:-build}"
# Flows that need more than a fresh vault run in their own workflow:
# CloudSafetyFlowTests (native-sync-safety.yml, it empties the vault it is
# given), RankTests (native-search.yml), TauriMoveFlowTests
# (ios-native-handoff.yml, it reads what TauriMoveSeed leaves),
# testSharedPostLands (ios-native-share.yml, the share sheet saves its post).
# TourTests films the app for the overview and checks nothing.
own=" TourTests CloudSafetyFlowTests RankTests TauriMoveFlowTests XBookmarksTests/testSharedPostLands "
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
naming="NamingTests"
memory="MemoryFlowTests"
vaults="types search page daily scroll naming memory"
# Flows that get the phone and a vault to themselves: each test of VaultTests
# and FirstReadLinkTests starts from a new install, and SyncTests deletes notes.
tests() { sed -nE "s|^ +func (test[A-Za-z0-9_]*)\(.*|$1/\1|p" "KoreNativeUITests/$1.swift"; }
alone="$(tests VaultTests) $(tests FirstReadLinkTests) SyncTests"
# Only a Debug build talks to a stand-in for GitHub.
[ "$CONFIGURATION" != Release ] || own+="SyncTests/testConnectSyncDisconnect SyncTests/testPausedDeletions "

# The flows asked for that run in the $1 group (ci, a vault or one of $alone),
# as xcodebuild arguments; none when there are none.
selected() {
  local group="$1" flow class home name; shift
  if [ "$1" = all ]; then
    case " $vaults " in *" $group "*) set -- ${!group} ;; *) set -- "$group" ;; esac
    [ "$group" = ci ] || { printf -- '-only-testing:KoreNativeUITests/%s\n' "$@"; return; }
    echo -only-testing:KoreNativeUITests
    printf -- '-skip-testing:KoreNativeUITests/%s\n' $(for name in $vaults; do echo ${!name}; done) $alone
    return
  fi
  for flow in "$@"; do
    class="${flow%%/*}"
    case "$own" in *" $class "* | *" $flow "*) [ "$group" != ci ] || echo "$flow does not run here" >&2; continue ;; esac
    home=ci
    for name in $vaults; do
      case " ${!name} " in *" $class "*) home=$name ;; esac
    done
    for name in $alone; do
      # A test of a class that runs alone, or a class whose tests each do.
      case "$flow/" in "$name/"*) home="$name" ;; esac
      case "$name" in "$flow/"*) home=; [ "$name" != "$group" ] || echo "-only-testing:KoreNativeUITests/$name" ;; esac
    done
    [ "$home" != "$group" ] || echo "-only-testing:KoreNativeUITests/$flow"
  done
}

# Whether the stand-in answers this Mac, and what the app's own requests met.
github_says() {
  curl -sS -m 5 -o /dev/null -w 'The stand-in answers %{http_code} in %{time_total} s\n' "http://127.0.0.1:$github/repos/open/notes" 2>&1 || true
  xcrun simctl spawn "$DEVICE" log show --last 40s --style compact \
    --predicate 'process == "Kore Native" AND (subsystem == "com.apple.CFNetwork" OR subsystem == "com.apple.network")' 2>/dev/null | tail -40 | cut -c1-300 || true
}

# shellcheck disable=SC2086
[ "$schemes" != apart ] || { echo $own; exit; }
mkdir -p shots
app=$(find "$build/Build/Products" -name "Kore Native.app" -maxdepth 3 | head -1)
# The Kore Cloud AgentApprovalFlowTests talks to, and the GitHub of SyncTests and VaultTests.
cloud=8791 github=8777
python3 ci/flow-cloud.py $cloud &
cloudPID=$! githubPID=
trap 'kill $cloudPID $githubPID 2>/dev/null || true' EXIT
red=0
for scheme in $schemes; do
  for group in ci $vaults $alone; do
    only=$(selected "$group" "$@")
    [ -n "$only" ] || continue
    for name in $own; do only+=" -skip-testing:KoreNativeUITests/$name"; done
    case " $vaults " in
      *" $group "*) maker="bench/make-$group-vault.py" ;;
      # So large that its first read takes seconds.
      *) case "$group" in FirstReadLinkTests/*) maker=bench/make-big-vault.py ;; *) maker=ci/make-vault.py ;; esac ;;
    esac
    # The daily vault draws its pictures with Pillow, which the runners don't carry.
    [ "$group" != daily ] || python3 -c 'import PIL' 2>/dev/null || python3 -m pip install --quiet --user --break-system-packages pillow
    log="flows-${group//\//-}-$scheme.log"
    # A fresh phone and vault each time: what light writes, dark must not find.
    # A test cut short can leave a folder it had locked.
    [ ! -d ci-vault ] || chmod -R u+w ci-vault
    rm -rf ci-vault
    python3 "$maker" "$PWD/ci-vault"
    # A GitHub as it starts, too.
    [ -z "$githubPID" ] || { kill $githubPID; wait $githubPID; } 2> /dev/null || true
    python3 bench/sync/mock-remote.py $github --seed 2> "$build/github.log" &
    githubPID=$!
    xcrun simctl uninstall "$DEVICE" app.kore.native.proto || true
    xcrun simctl keychain "$DEVICE" reset
    xcrun simctl install "$DEVICE" "$app"
    # Contacts asks on a screen of its own, which no flow can press. On a
    # GitHub Mac the calendar's question may not come for a minute: a run
    # without this grant, on a Mac of ours, is what checks it.
    for data in microphone contacts calendar; do xcrun simctl privacy "$DEVICE" grant "$data" app.kore.native.proto; done
    xcrun simctl ui "$DEVICE" appearance "$scheme"
    TEST_RUNNER_KORE_FIXTURES="$PWD/bench/connector-fixtures" TEST_RUNNER_KORE_FLOW_CLOUD="http://127.0.0.1:$cloud" \
    TEST_RUNNER_KORE_GITHUB="http://127.0.0.1:$github" \
    TEST_RUNNER_KORE_VAULT="$PWD/ci-vault" TEST_RUNNER_KORE_SHOTS="$PWD/shots" TEST_RUNNER_KORE_SCHEME=$scheme \
      xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNative -configuration "$CONFIGURATION" \
      -destination "id=$DEVICE" -derivedDataPath "$build" $only 2>&1 \
      | tee "$log" | grep -E "error:|Test Case .* (passed|failed|skipped)|Executed|TEST EXECUTE (SUCCEEDED|FAILED)|\[motion\]" \
      | xcrun swift-demangle --simplified || true
    # A skipped flow checked nothing: red too.
    grep -q "TEST EXECUTE SUCCEEDED" "$log" && grep -qE "Executed [1-9]" "$log" && ! grep -qE "Test Case .* skipped" "$log" \
      || { echo "::error::flows red in $scheme ($group)"; red=1; echo "What the stand-in GitHub was asked:"; tail -20 "$build/github.log"
        case "$group" in *GitHub*) github_says ;; esac; }
  done
done
exit $red
