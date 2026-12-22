#!/bin/bash
# [DEBUG-syn30] Repeats the red order and its parts, one app launch each.
set -uo pipefail
cd "$(dirname "$0")/.."
end=$((SECONDS + ${BUDGET:-2700})); dumps=0
run() { # name, tests...
  local name=$1; shift; local only=() t; for t in "$@"; do only+=("-only-testing:KoreNativeTests/$t"); done
  [ $SECONDS -lt $end ] || { echo "SKIPPED $name: out of time"; return; }
  local from; from=$(date '+%Y-%m-%d %H:%M:%S')
  xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNativeUnit -destination "id=$DEVICE" -derivedDataPath build "${only[@]}" > probe.log 2>&1
  local red=$?
  echo "== $name exit=$red load=$(sysctl -n vm.loadavg)"
  grep -aE "RESULT|SYN30.*(error|failed|passed)" probe.log | cut -c1-300
  if [ $red != 0 ]; then
    grep -a "DEBUG-syn30\|error:" probe.log | cut -c1-300 | tail -60
    if [ $dumps -lt 3 ]; then
      dumps=$((dumps + 1)); echo "-- WebKit log $name"
      xcrun simctl spawn "$DEVICE" log show --style compact --info --start "$from" --predicate 'subsystem == "com.apple.WebKit"' 2>/dev/null \
        | grep -E "Throttl|uspend|esume|launch|Launch|erminat|didFail|loadData|didCommit|didFinish|Unresponsive|assertion" | cut -c1-260 | tail -220
    fi
  fi
}
P=WebCardProbeTests
# The order that was red 2 times of 3, first and last.
for i in 1 2 3; do run "real-$i" BlockSelectionTests EditorContentTests; done
for i in 1 2 3 4 5; do
  run "A$i" $P/testA_formulaAlone; run "B$i" $P/testB_afterAClosedDiagram; run "C$i" $P/testC_afterAClosedDiagramOnScreen; run "D$i" $P/testD_formulaAloneOnScreen
done
for i in 1 2; do run "E$i" $P/testE_longAfterAClosedDiagram; run "F$i" $P/testF_longAfterAClosedDiagramOnScreen; done
run G $P/testG_manyTimes
echo "== under load"
for n in $(seq "$(sysctl -n hw.ncpu)"); do yes > /dev/null & done; busy=$(jobs -p)
for i in 1 2 3; do run "load-B$i" $P/testB_afterAClosedDiagram; run "load-C$i" $P/testC_afterAClosedDiagramOnScreen; run "load-D$i" $P/testD_formulaAloneOnScreen; done
kill $busy
for i in 4 5 6 7; do run "real-$i" BlockSelectionTests EditorContentTests; done
