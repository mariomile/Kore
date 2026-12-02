#!/bin/bash
# usage: tauri_launch.sh <n> <out>
D=9C39DD6E-A4E2-4167-AF0B-FF90F3026110; N=$1; OUT=$2; : > $OUT
C=$(xcrun simctl get_app_container $D app.kore.ios data); LD="$C/Library/Application Support/app.kore.ios/logs"
for i in $(seq 1 $N); do
  xcrun simctl terminate $D app.kore.ios 2>/dev/null; sleep 3
  L=$(ls -t "$LD"/* | head -1); start=$(wc -l < "$L")
  t0=$(python3 -c 'import time;print(time.time())')
  xcrun simctl launch $D app.kore.ios >/dev/null
  for t in $(seq 1 60); do tail -n +$((start+1)) "$L" | grep -q "launch:" && break; sleep 0.5; done
  sleep 4
  line=$(tail -n +$((start+1)) "$L" | grep "launch:" | head -1)
  ts=$(echo "$line" | cut -c1-26)
  wall=$(python3 -c "import datetime,sys;t=datetime.datetime.fromisoformat('$ts'+'+00:00').timestamp();print(round((t-$t0)*1000))")
  pid=$(xcrun simctl spawn $D launchctl list | awk '/UIKitApplication:app.kore.ios\[/{print $1}')
  echo "run $i launch_cmd_to_first_editor_ms=$wall pid=$pid | $(echo "$line" | sed 's/.*launch: //')" >> $OUT
  tail -n +$((start+1)) "$L" | grep index_reconcile | sed 's/^/   /' >> $OUT
done
