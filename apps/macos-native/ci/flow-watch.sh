#!/bin/bash
# Watches the flows' log. No line for five minutes is a flow stuck past its
# own time limit: prints where Kore's main thread is, then ends that Kore (the
# test runner when no Kore is left), so the flow fails and the next ones run. Usage: flow-watch.sh <log>
log=$1
while sleep 30; do
  [ -f "$log" ] || continue
  [ $(($(date +%s) - $(stat -f %m "$log"))) -ge 300 ] || continue
  echo "[e2e] no line for five minutes, after:"; tail -3 "$log" | cut -c1-300
  app='Kore Native.app/Contents/MacOS/Kore Native'
  pgrep -f "$app" >/dev/null || app='KoreMacUITests-Runner'
  for pid in $(pgrep -f "$app" | head -3); do
    echo "::group::[e2e] stuck: $(ps -o command= -p "$pid" | cut -c1-200)"
    sample "$pid" 3 -mayDie 2>&1 | head -160
    echo "::endgroup::"
    kill -9 "$pid"
  done
  touch "$log"
done
