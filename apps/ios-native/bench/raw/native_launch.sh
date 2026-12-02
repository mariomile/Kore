#!/bin/bash
# usage: native_launch.sh <vault> <n> <out>
D=9C39DD6E-A4E2-4167-AF0B-FF90F3026110; V=$1; N=$2; OUT=$3; : > $OUT
for i in $(seq 1 $N); do
  xcrun simctl terminate $D app.kore.native.proto 2>/dev/null; sleep 3
  t0=$(perl -MTime::HiRes=time -e 'printf "%.3f", time')
  (xcrun simctl launch --console-pty $D app.kore.native.proto -KoreVaultPath $V | perl -MTime::HiRes=time -ne 'BEGIN{$|=1} printf "%.3f %s", time, $_' > /tmp/kbench/run.txt 2>&1) &
  for t in $(seq 1 60); do grep -q footprint_mb /tmp/kbench/run.txt && break; sleep 0.5; done
  sleep 1
  echo "--- run $i t0=$t0" >> $OUT
  grep kore-native /tmp/kbench/run.txt | awk -v t0=$t0 '{printf "%s  (wall_since_launch_cmd_ms=%d)\n", substr($0, index($0,$2)), ($1-t0)*1000}' >> $OUT
  xcrun simctl terminate $D app.kore.native.proto 2>/dev/null
  pkill -f "simctl launch --console-pty $D app.kore.native.proto" 2>/dev/null
done
