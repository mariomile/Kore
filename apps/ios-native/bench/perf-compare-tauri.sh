#!/bin/bash
# CPU and RAM of Kore Native next to the Kore Tauri release, on the same
# synthetic 5k vault and simulator (bench/instant.md, "Native vs Tauri").
# Run once per Native build, through the machine lock:
#
#   scripts/heavy apps/ios-native/bench/perf-compare-tauri.sh [native.app] [runs]
#
# Needs Kore Tauri (app.kore.ios) installed on the simulator and set to keep
# its notes on the device (perf-vs-tauri.md, steps 3 to 5: one tap on "Or,
# use this device only" after installing). Native defaults to the perf
# gate's Release build. For each app and each of the runs: a cold launch,
# memory of every process of the app 15 s later, the CPU seconds of those
# 15 s, then the CPU of 20 s idle. Tauri's processes are the app plus its
# WebKit WebContent, GPU and Networking processes.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
D=${D:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}
NAT_ID=app.kore.native.proto
TAURI_ID=app.kore.ios
native_app="${1:-$here/build-perf/Build/Products/Release-iphonesimulator/Kore Native.app}"
runs=${2:-3}
work="${TMPDIR:-/tmp}/kore-native-perf"
out="$work/compare"
mkdir -p "$out"

pids_of() {
  case $1 in
  native) xcrun simctl spawn "$D" launchctl list | awk '/UIKitApplication:app.kore.native.proto\[/{print $1}' ;;
  tauri)
    xcrun simctl spawn "$D" launchctl list | awk '/UIKitApplication:app.kore.ios\[/{print $1}'
    ls=$(ps -axo pid,command | grep "launchd_sim" | grep "$D" | grep -v grep | awk '{print $1}' | head -1)
    ps -axo pid,ppid,command | awk -v ls="$ls" '$2==ls && /com.apple.WebKit.(WebContent|GPU|Networking)/ {print $1}' ;;
  esac
}
cpu_s() { ps -o time= -p "$1" 2>/dev/null | awk -F: '{ if (NF==3) print $1*3600+$2*60+$3; else print $1*60+$2 }'; }
fp_mb() { footprint -p "$1" 2>/dev/null | sed -nE 's/.*[Ff]ootprint: ([0-9.]+) (KB|MB|GB).*/\1 \2/p' | head -1 | awk '{v=$1; if($2=="KB")v/=1024; if($2=="GB")v*=1024; print v}'; }
sum_of() { # sum_of <fn> <app>: the fn summed over the app's processes
  local total=0 p v
  for p in $(pids_of "$2"); do v=$($1 "$p"); total=$(python3 -c "print(${total}+${v:-0})"); done
  echo "$total"
}

xcrun simctl boot "$D" 2>/dev/null || true
xcrun simctl bootstatus "$D" -b > /dev/null 2>&1
xcrun simctl get_app_container "$D" "$TAURI_ID" data > /dev/null 2>&1 || { echo "compare: Kore Tauri ($TAURI_ID) is not installed; see perf-vs-tauri.md" >&2; exit 1; }
[ -d "$native_app" ] || { echo "compare: no Native app at $native_app (run scripts/perf-gate.sh first)" >&2; exit 1; }
src=$(ls -d "$work"/vault-* 2>/dev/null | head -1)
[ -n "$src" ] || { echo "compare: no bench vault in $work (run scripts/perf-gate.sh first)" >&2; exit 1; }

# The same vault for both. Tauri reads its container's Documents and indexes it once.
C=$(xcrun simctl get_app_container "$D" "$TAURI_ID" data)
xcrun simctl terminate "$D" "$TAURI_ID" 2>/dev/null
if [ ! -f "$C/Documents/.kore/bench-vault-$(basename "$src")" ]; then
  echo "compare: Tauri indexes the bench vault (first launch, 30 s)"
  rm -rf "$C/Documents" && cp -Rc "$src" "$C/Documents" && rm -rf "$C/Documents/.kore"
  xcrun simctl launch "$D" "$TAURI_ID" > /dev/null; sleep 30
  xcrun simctl terminate "$D" "$TAURI_ID" 2>/dev/null
  touch "$C/Documents/.kore/bench-vault-$(basename "$src")"
fi
# The gate's path and the notes' own dates: the meaning index Native keeps
# for this vault stays valid, so launch CPU is the app's, not a re-embedding.
rm -rf "$work/vault" && cp -Rpc "$src" "$work/vault"
xcrun simctl terminate "$D" "$NAT_ID" 2>/dev/null
xcrun simctl install "$D" "$native_app"
# One warm launch until Native's meaning index is complete (as the gate's
# launch 0), so the runs below never count an embedding pass.
xcrun simctl launch --console-pty "$D" "$NAT_ID" -KoreVaultPath "$work/vault" > "$out/warm.log" 2>&1 &
for _ in $(seq 1 300); do grep -q "semantic_index" "$out/warm.log" && break; sleep 2; done
grep -q "semantic_index" "$out/warm.log" || echo "compare: Native's meaning index did not finish" >&2
kill %1 2>/dev/null

: > "$out/rows.txt"
for app in native tauri; do
  for i in $(seq 1 "$runs"); do
    xcrun simctl terminate "$D" "$NAT_ID" 2>/dev/null; xcrun simctl terminate "$D" "$TAURI_ID" 2>/dev/null; sleep 3
    if [ "$app" = native ]; then (xcrun simctl launch --console-pty "$D" "$NAT_ID" -KoreVaultPath "$work/vault" > "$out/native-$i.log" 2>&1 &)
    else xcrun simctl launch "$D" "$TAURI_ID" > /dev/null; fi
    sleep 15
    mem=$(sum_of fp_mb "$app")
    c15=$(sum_of cpu_s "$app")
    sleep 20
    c35=$(sum_of cpu_s "$app")
    echo "$app $mem $c15 $c35" | tee -a "$out/rows.txt"
    pkill -f "simctl launch --console-pty $D $NAT_ID" 2>/dev/null
  done
done
xcrun simctl terminate "$D" "$NAT_ID" 2>/dev/null; xcrun simctl terminate "$D" "$TAURI_ID" 2>/dev/null

python3 - "$out/rows.txt" "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$(xcrun simctl get_app_container "$D" "$TAURI_ID")/Info.plist")" <<'PY'
import statistics, sys
rows = [l.split() for l in open(sys.argv[1]) if l.strip()]
med = lambda xs: statistics.median(xs)
print(f"\n| Metric (median of runs) | Native | Tauri {sys.argv[2]} | Native / Tauri |")
print("|---|---|---|---|")
for label, f in [("RAM 15 s after launch (MB)", lambda r: float(r[1])),
                 ("CPU seconds, first 15 s", lambda r: float(r[2])),
                 ("CPU idle, 20 s after that (%)", lambda r: (float(r[3]) - float(r[2])) / 20 * 100)]:
    n = med([f(r) for r in rows if r[0] == "native"]); t = med([f(r) for r in rows if r[0] == "tauri"])
    print(f"| {label} | {n:.2f} | {t:.2f} | {n / t if t else float('nan'):.2f}x |")
PY
