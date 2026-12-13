#!/bin/bash
# Kore Native vs Kore Tauri on one iOS Simulator. Procedure: perf-vs-tauri.md.
#
#   perf-vs-tauri.sh <command> [args]
#
# Measuring commands only read and sample. Input (taps, typing, swipes) is sent
# separately with the simulator control tool, because `simctl` cannot inject
# touches or keys; each such step says so in perf-vs-tauri.md.
#
# Env: D (simulator UDID), W (work dir), RAW (output dir for raw logs),
#      NAT_ID, TAURI_ID (bundle ids).
set -u
D=${D:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}
W=${W:-/private/tmp/kbench-perf}
RAW=${RAW:-$(cd "$(dirname "$0")" && pwd)/raw/2026-12-13}
NAT_ID=${NAT_ID:-app.kore.native.proto}
TAURI_ID=${TAURI_ID:-app.kore.ios}
mkdir -p "$W" "$RAW"

now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
pids_of() { # every host pid of one app: the app and, for Tauri, WebContent/GPU/Networking
  case $1 in
    native) xcrun simctl spawn "$D" launchctl list | awk '/UIKitApplication:app.kore.native.proto\[/{print $1}' ;;
    tauri)  { xcrun simctl spawn "$D" launchctl list | awk '/UIKitApplication:app.kore.ios\[/{print $1}'
              ls=$(ps -axo pid,command | grep "launchd_sim" | grep "$D" | grep -v grep | awk '{print $1}' | head -1)
              ps -axo pid,ppid,command | awk -v ls="$ls" '$2==ls && /com.apple.WebKit.(WebContent|GPU|Networking)/ {print $1}'; } ;;
  esac
}
fp_mb() { footprint -p "$1" 2>/dev/null | sed -nE 's/.*[Ff]ootprint: ([0-9.]+) (KB|MB|GB).*/\1 \2/p' | head -1 | awk '{v=$1; if($2=="KB")v/=1024; if($2=="GB")v*=1024; print v}'; }
stats() { # stdin: one number per line -> n median min max p95
  python3 -c '
import sys
v=sorted(float(x) for x in sys.stdin.read().split())
if not v: print("n=0"); sys.exit()
q=lambda p: v[min(len(v)-1,int(len(v)*p))]
print("n=%d median=%.2f min=%.2f max=%.2f p95=%.2f"%(len(v),v[len(v)//2] if len(v)%2 else (v[len(v)//2-1]+v[len(v)//2])/2,v[0],v[-1],q(.95)))'
}

cmd=${1:-help}; shift || true
case $cmd in

# --- build and install ------------------------------------------------------
setup-vaults) # setup-vaults <generated vault dir>: the two Native vaults (no index / Tauri-built index)
  src=$1
  rm -rf "$W/vault-native" "$W/vault-native-idx"
  cp -Rc "$src" "$W/vault-native"
  C=$(xcrun simctl get_app_container "$D" "$TAURI_ID" data)
  cp -Rc "$C/Documents" "$W/vault-native-idx"   # the vault Tauri indexed, with its .kore/index.sqlite
  echo "native vaults: $W/vault-native (no index), $W/vault-native-idx (index built by Tauri)" ;;

# --- cold launch ------------------------------------------------------------
launch-native) # launch-native <vault> <n> <out>
  V=$1; N=$2; OUT=$3; : > "$OUT"
  for i in $(seq 1 "$N"); do
    xcrun simctl terminate "$D" $NAT_ID 2>/dev/null; sleep 3
    t0=$(now)
    (xcrun simctl launch --console-pty "$D" $NAT_ID -KoreVaultPath "$V" | perl -MTime::HiRes=time -ne 'BEGIN{$|=1} printf "%.3f %s", time, $_' > "$W/run.txt" 2>&1) &
    for t in $(seq 1 60); do grep -q footprint_mb "$W/run.txt" 2>/dev/null && break; sleep 0.5; done
    sleep 1
    echo "--- run $i t0=$t0" >> "$OUT"
    grep kore-native "$W/run.txt" | awk -v t0="$t0" '{printf "%s  (wall_since_launch_cmd_ms=%d)\n", substr($0, index($0,$2)), ($1-t0)*1000}' >> "$OUT"
    xcrun simctl terminate "$D" $NAT_ID 2>/dev/null
    pkill -f "simctl launch --console-pty $D $NAT_ID" 2>/dev/null
  done ;;

launch-tauri) # launch-tauri <n> <out>: wall clock to the app's own "first note editor" log line
  N=$1; OUT=$2; : > "$OUT"
  C=$(xcrun simctl get_app_container "$D" $TAURI_ID data); LD="$C/Library/Application Support/app.kore.ios/logs"
  for i in $(seq 1 "$N"); do
    xcrun simctl terminate "$D" $TAURI_ID 2>/dev/null; sleep 3
    L=$(ls -t "$LD"/* | head -1); start=$(wc -l < "$L")
    t0=$(now)
    xcrun simctl launch "$D" $TAURI_ID >/dev/null
    for t in $(seq 1 60); do tail -n +$((start+1)) "$L" | grep -q "launch:" && break; sleep 0.5; done
    sleep 4
    line=$(tail -n +$((start+1)) "$L" | grep "launch:" | head -1)
    ts=$(echo "$line" | cut -c1-26)
    wall=$(python3 -c "import datetime;t=datetime.datetime.fromisoformat('$ts'+'+00:00').timestamp();print(round((t-$t0)*1000))")
    echo "run $i launch_cmd_to_first_editor_ms=$wall | $(echo "$line" | sed 's/.*launch: //')" >> "$OUT"
  done ;;

# --- memory and CPU ---------------------------------------------------------
mem) # mem <native|tauri> <label> <out>: footprint of every process of the app
  app=$1; label=$2; OUT=$3
  { echo "## $label $(date +%T)"; for p in $(pids_of "$app"); do footprint -p "$p" 2>/dev/null | grep -E "^[^ ].*\[[0-9]+\]: " ; done; } | tee -a "$OUT"
  total=0
  for p in $(pids_of "$app"); do
    mb=$(fp_mb "$p")
    total=$(python3 -c "print(round($total+${mb:-0},1))")
  done
  echo "total_mb=$total" | tee -a "$OUT" ;;

memwatch) # memwatch <native|tauri> <seconds> <out>: total footprint every second; prints the peak
  app=$1; secs=$2; OUT=$3; : > "$OUT"
  for s in $(seq 1 "$secs"); do
    total=0
    for p in $(pids_of "$app"); do
      mb=$(fp_mb "$p")
      total=$(python3 -c "print(round($total+${mb:-0},1))")
    done
    echo "$s $total" >> "$OUT"; sleep 0.5
  done
  awk '{print $2}' "$OUT" | sort -n | tail -1 | sed 's/^/peak_mb=/' ;;

cpu) # cpu <native|tauri> <seconds> <out>: summed %CPU of the app's processes, 1 s samples (first sample dropped)
  app=$1; secs=$2; OUT=$3; : > "$OUT"
  args=(); for p in $(pids_of "$app"); do args+=(-pid "$p"); done
  top -l $((secs+1)) -s 1 "${args[@]}" -stats pid,command,cpu 2>/dev/null | awk '
    /^PID/ {blk++; next}
    blk>=2 && NF>=3 && $1 ~ /^[0-9]+$/ {sum[blk]+=$NF}
    END {for (b=2;b<=blk;b++) print sum[b]+0}' | tee "$OUT" | stats ;;

# --- video (scroll fps, search, launch) ------------------------------------
rec) # rec <seconds> <out.mp4>: record the simulator screen
  rm -f "$2"
  xcrun simctl io "$D" recordVideo --codec h264 --force "$2" > "$W/rec.log" 2>&1 &
  r=$!; sleep "$1"; kill -INT $r; wait $r 2>/dev/null; ls -la "$2" ;;
rec-start) rm -f "$1"; xcrun simctl io "$D" recordVideo --codec h264 --force "$1" > "$W/rec.log" 2>&1 & echo $! > "$W/rec.pid" ;;
rec-stop) kill -INT "$(cat "$W/rec.pid")"; sleep 2; ls -la "$1" ;;
frames) python3 "$(dirname "$0")/raw/frames.py" "$1" ;;   # onset and settle of a change
scroll) python3 "$(dirname "$0")/raw/scroll.py" "$1" ;;   # fps and gaps of a scroll recording

# --- note open --------------------------------------------------------------
open-native) # open-native <vault-relative path> : korenative://open, timer in the app console
  enc=$(python3 -c "import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))" "$1")
  xcrun simctl openurl "$D" "korenative://open?path=$enc" ;;
open-tauri) # open-tauri <note title> : kore://note/<title>, timer from the probe (see patches)
  enc=$(python3 -c "import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))" "$1")
  xcrun simctl openurl "$D" "kore://note/$enc" ;;

native-console-start) # native-console-start <vault> : launch with the console piped to $W/native-console.log
  xcrun simctl terminate "$D" $NAT_ID 2>/dev/null; sleep 2; : > "$W/native-console.log"
  (xcrun simctl launch --console-pty "$D" $NAT_ID -KoreVaultPath "$1" > "$W/native-console.log" 2>&1) &
  sleep 4 ;;
native-console-stop) pkill -f "simctl launch --console-pty $D $NAT_ID" 2>/dev/null; xcrun simctl terminate "$D" $NAT_ID 2>/dev/null ;;
tauri-log) # tauri-log : path of today's Tauri log (the probe's [kore-tauri] lines land here)
  C=$(xcrun simctl get_app_container "$D" $TAURI_ID data); ls -t "$C/Library/Application Support/app.kore.ios/logs"/* | head -1 ;;

pids) pids_of "$1" ;;
stats) stats ;;
*) sed -n 2,14p "$0" ;;
esac
