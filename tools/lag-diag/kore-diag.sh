#!/bin/bash
# Kore lag diagnostics for the Mac. READ-ONLY: it observes processes and reads
# sizes, settings and logs. It writes only inside its own "out" folder, next
# to this script. It never stops, starts or changes anything else.
#
#   kore-diag.sh snapshot          one-minute picture of the Mac and of Kore
#   kore-diag.sh record [seconds]  flight recorder (default 1200 s = 20 min)
#   kore-diag.sh record-detached [seconds]  the same, left running on its own
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
VAULT="$HOME/Vaults/marioverse.ai"
LOGDIR="$HOME/Library/Logs/app.kore.desktop"
SETTINGS="$HOME/Library/Application Support/kore/settings.json"
MODE="${1:-snapshot}"
if [ "$MODE" = "record-detached" ]; then
  # Own session, no terminal: it keeps recording after the caller goes away.
  perl -MPOSIX -e 'fork and exit; POSIX::setsid(); open STDIN, "</dev/null"; open STDOUT, ">/dev/null"; open STDERR, ">/dev/null"; exec @ARGV' /bin/bash "$HERE/$(basename "$0")" record "${2:-1200}"
  echo "recorder started for ${2:-1200} s, output under $HERE/out/record-*"
  exit 0
fi
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="$HERE/out/$MODE-$STAMP"
mkdir -p "$OUT" && cd "$OUT" || exit 1

say() { printf '\n===== %s =====\n' "$*"; }

kore_main_pid() {
  local pid
  pid=$(pgrep -f "/Applications/Kore.app/Contents/MacOS/kore-open" | head -1)
  [ -z "$pid" ] && pid=$(pgrep -x kore-open | head -1)
  echo "$pid"
}

# pid responsible_pid %cpu rss_kb etime name, for every WebKit helper process.
webkit_table() {
  /usr/bin/python3 - <<'PY' 2>/dev/null
import ctypes, subprocess
try:
    lib = ctypes.CDLL('/usr/lib/libSystem.B.dylib')
    fn = lib.responsibility_get_pid_responsible_for_pid
    fn.restype = ctypes.c_int
except Exception:
    fn = None
out = subprocess.run(['ps', '-Ao', 'pid=,%cpu=,rss=,etime=,comm='], capture_output=True, text=True).stdout
for line in out.splitlines():
    parts = line.split(None, 4)
    if len(parts) < 5 or 'com.apple.WebKit' not in parts[4]:
        continue
    pid, cpu, rss, etime, comm = parts
    resp = fn(int(pid)) if fn else -1
    print(pid, resp, cpu, rss, etime, comm.rsplit('/', 1)[-1])
PY
}

resolve_pids() {
  MAIN="$(kore_main_pid)"
  webkit_table > webkit-procs.txt
  WEB=""; GPU=""; NET=""
  if [ -n "$MAIN" ]; then
    WEB=$(awk -v m="$MAIN" '$2==m && $6 ~ /WebContent/ {print $1}' webkit-procs.txt | tr '\n' ' ')
    GPU=$(awk -v m="$MAIN" '$2==m && $6 ~ /GPU/ {print $1}' webkit-procs.txt | tr '\n' ' ')
    NET=$(awk -v m="$MAIN" '$2==m && $6 ~ /Networking/ {print $1}' webkit-procs.txt | tr '\n' ' ')
  fi
  WS=$(pgrep -x WindowServer | head -1)
  PIDARGS=""
  for pid in $MAIN $WEB $GPU $NET $WS; do PIDARGS="$PIDARGS -pid $pid"; done
}

gpu_line() {
  printf '%s ' "$(date +%T)"
  ioreg -r -d 1 -w 0 -c IOAccelerator 2>/dev/null | grep -oE '"(Device|Renderer|Tiler) Utilization %"=[0-9]+' | tr '\n' ' '
  echo
}

user_line() {
  # time, frontmost app, seconds since the last keyboard/mouse/trackpad input
  local front idle
  front=$(lsappinfo info -only name "$(lsappinfo front 2>/dev/null)" 2>/dev/null | sed 's/.*="\(.*\)"/\1/')
  idle=$(ioreg -c IOHIDSystem 2>/dev/null | awk '/HIDIdleTime/ {printf "%.1f", $NF/1000000000; exit}')
  echo "$(date +%T) front=$front idle=${idle}s"
}

sample_summary() {
  # threads with their sample counts, then the heaviest leaf frames
  local file="$1"
  [ -s "$file" ] || { echo "(no sample file: $(cat "${file%.txt}.log" 2>/dev/null | head -3))"; return; }
  grep -E '^ +[0-9]+ Thread_' "$file" | sed 's/^ *//' | sort -rn | head -14
  awk '/^Sort by top of stack/{on=1} /^Binary Images/{on=0} on' "$file" | head -32
}

with_timeout() { perl -e 'alarm shift; exec @ARGV' "$@"; }

snapshot() {
  resolve_pids

  # Collectors that must overlap in time: 30 s of per-process CPU, GPU load,
  # user activity, and 10 s stack samples of Kore's processes.
  [ -n "$PIDARGS" ] && top -l 31 -s 1 $PIDARGS -stats pid,command,cpu,mem,threads,time > kore-top-30s.txt 2>&1 &
  ( i=0; while [ $i -lt 30 ]; do gpu_line; i=$((i+1)); sleep 1; done ) > gpu-30s.txt 2>&1 &
  ( i=0; while [ $i -lt 30 ]; do user_line; i=$((i+1)); sleep 1; done ) > user-30s.txt 2>&1 &
  [ -n "$MAIN" ] && sample "$MAIN" 10 2 -file "$OUT/sample-main.txt" > sample-main.log 2>&1 &
  for pid in $WEB; do sample "$pid" 10 2 -file "$OUT/sample-web-$pid.txt" > "sample-web-$pid.log" 2>&1 & done
  for pid in $GPU; do sample "$pid" 10 2 -file "$OUT/sample-gpu-$pid.txt" > "sample-gpu-$pid.log" 2>&1 & done

  {
    say "when / machine"
    date; sw_vers | tr '\n' ' '; echo; uptime
    sysctl -n machdep.cpu.brand_string
    echo "cpus=$(sysctl -n hw.ncpu) perf=$(sysctl -n hw.perflevel0.physicalcpu 2>/dev/null) eff=$(sysctl -n hw.perflevel1.physicalcpu 2>/dev/null) ram_gb=$(( $(sysctl -n hw.memsize) / 1073741824 ))"
    say "power / thermal"
    pmset -g 2>/dev/null | grep -iE "lowpowermode|powermode|hibernatemode"
    pmset -g therm 2>&1 | grep -v "^Note"
    pmset -g batt 2>/dev/null | head -3
    say "memory"
    sysctl vm.swapusage
    memory_pressure 2>/dev/null | grep -E "free percentage|Swapins|Swapouts|Pageins|Pageouts|Pages free|Pages used by compressor"
    vm_stat | head -24
    say "disk"
    df -h / "$HOME" 2>/dev/null | cut -c1-110
    say "accessibility display options"
    echo "reduceTransparency=$(defaults read com.apple.universalaccess reduceTransparency 2>/dev/null) reduceMotion=$(defaults read com.apple.universalaccess reduceMotion 2>/dev/null)"
    say "displays"
    system_profiler SPDisplaysDataType 2>/dev/null | grep -vE '^\s*$' | head -36
  } > system.txt 2>&1

  {
    say "top 40 by CPU (second of two 5 s samples)"
    top -l 2 -s 5 -o cpu -n 40 -stats pid,command,cpu,mem,threads,state,time | awk '/^Processes:/{block++} block==2'
    say "top 30 by memory"
    top -l 1 -o mem -n 30 -stats pid,command,mem,cpu,time | awk 'show; /^PID/{show=1; print}'
    say "cpu and memory summed by program (ps, recent average)"
    ps -Ao %cpu=,rss=,comm= | awk '{cpu=$1; rss=$2; $1=""; $2=""; sub(/^ +/,""); parts=split($0,seg,"/"); name=seg[parts]; csum[name]+=cpu; msum[name]+=rss; count[name]++} END{for (name in csum) printf "%7.1f%% %8.0f MB %4d  %s\n", csum[name], msum[name]/1024, count[name], name}' | sort -rn | head -45
    say "memory summed by program, top 30"
    ps -Ao rss=,comm= | awk '{rss=$1; $1=""; sub(/^ +/,""); parts=split($0,seg,"/"); name=seg[parts]; msum[name]+=rss; count[name]++} END{for (name in msum) printf "%8.0f MB %4d  %s\n", msum[name]/1024, count[name], name}' | sort -rn | head -30
    say "process counts of interest"
    for pattern in "kore-open" "kore mcp" "claude" "node" "cargo|rustc" "Simulator|CoreSimulator" "git " "fileproviderd" "mdworker|mds_stores" "Runner.Listener|Runner.Worker" "Virtualization|qemu|OrbStack|colima|docker" "xcodebuild" "Chrom" "playwright" "vite|esbuild|turbo|tsc"; do
      echo "$pattern: $(ps -Ao command | grep -E -- "$pattern" | grep -vc grep)"
    done
    say "total processes / threads"
    ps -Ao pid | wc -l
  } > processes.txt 2>&1

  {
    say "Kore app"
    echo "main pid: ${MAIN:-NOT RUNNING}   webcontent: ${WEB:-none}   gpu: ${GPU:-none}   networking: ${NET:-none}"
    defaults read /Applications/Kore.app/Contents/Info.plist CFBundleShortVersionString 2>/dev/null
    [ -n "$MAIN" ] && ps -o pid,ppid,%cpu,%mem,rss,etime,lstart,command -p "$MAIN" | cut -c1-240
    say "all kore-related processes (app flavors, CLI, MCP servers, capture host)"
    ps -Ao pid,ppid,%cpu,rss,etime,command | grep -iE "kore" | grep -vE "grep|kore-diag" | cut -c1-230
    say "WebKit helpers of Kore (pid responsible %cpu rss_kb etime name)"
    [ -n "$MAIN" ] && awk -v m="$MAIN" '$2==m' webkit-procs.txt
    echo "all WebKit helpers on this Mac: $(wc -l < webkit-procs.txt)"
    say "Kore main process threads by CPU"
    [ -n "$MAIN" ] && ps -M -p "$MAIN" 2>/dev/null | awk 'NR>1 {cpu=(NF>=9)?$4:$2; print cpu, $0}' | sort -rn | head -12 | cut -c1-160
    say "settings.json (app settings, no secrets live here)"
    cat "$SETTINGS" 2>/dev/null | head -150
    say "vault .kore.json"
    cat "$VAULT/.kore.json" 2>/dev/null | head -60
    say "vault index files"
    ls -la "$VAULT/.kore/" 2>/dev/null | head -30
    du -sh "$VAULT/.kore" "$VAULT/.git" 2>/dev/null
    ( cd "$VAULT" 2>/dev/null && git count-objects -v 2>/dev/null )
    echo "markdown files: $(find "$VAULT" \( -name .git -o -name node_modules \) -prune -o -type f -name '*.md' -print 2>/dev/null | wc -l)"
    say "who has the index open (program, pid)"
    lsof "$VAULT/.kore/index.sqlite" 2>/dev/null | awk 'NR>1 {print $1, $2}' | sort | uniq -c
    say "files changed in the vault in the last 10 minutes, by folder"
    find "$VAULT" -path "$VAULT/.git/objects" -prune -o -type f -mmin -10 -print 2>/dev/null | sed "s|$VAULT/||" | awk -F/ '{ if (NF>1) print $1"/"$2; else print "(root file)" }' | sort | uniq -c | sort -rn | head -20
    say "launchd jobs that may touch the vault"
    launchctl list 2>/dev/null | grep -iE "kore|marioverse|vault|sync|obsidian|granola|brain"
    say "Kore log folder"
    ls -la "$LOGDIR" 2>/dev/null | tail -9
    LATEST=$(ls -t "$LOGDIR"/kore.*.log 2>/dev/null | head -1)
    if [ -n "$LATEST" ]; then
      say "log lines per minute, last 30 minutes with activity ($LATEST)"
      awk '{print substr($1,1,16)}' "$LATEST" | sort | uniq -c | tail -30
      say "log warnings and errors, last 40"
      grep -E " (WARN|ERROR) " "$LATEST" | tail -40 | cut -c1-260
      say "log tail, last 120 lines"
      tail -n 120 "$LATEST" | cut -c1-260
    fi
    say "macOS hang/crash reports mentioning Kore or WebKit (last 14 days)"
    find "$HOME/Library/Logs/DiagnosticReports" /Library/Logs/DiagnosticReports -maxdepth 2 -type f -mtime -14 2>/dev/null | grep -iE "kore|webkit|webcontent" | tail -20
    say "system log, last 15 min: Kore/WebKit unresponsive, jetsam, crashes"
    with_timeout 45 log show --last 15m --style compact --predicate '(process == "kore-open" OR process BEGINSWITH "com.apple.WebKit") AND (eventMessage CONTAINS[c] "unresponsive" OR eventMessage CONTAINS[c] "responsive" OR eventMessage CONTAINS[c] "jetsam" OR eventMessage CONTAINS[c] "crash" OR eventMessage CONTAINS[c] "memory pressure" OR eventMessage CONTAINS[c] "exceeded")' 2>&1 | tail -40 | cut -c1-260
  } > kore.txt 2>&1

  wait

  {
    echo "KORE LAG SNAPSHOT $STAMP  (folder: $OUT)"
    cat system.txt
    cat processes.txt
    say "Kore per-process CPU, 30 x 1 s (first sample of top is not meaningful)"
    awk '/^PID/{block++; next} block>1 && NF>=3 && $1 ~ /^[0-9]+$/ {key=$1" "$2; if (!(key in vals)) order[++count]=key; vals[key]=vals[key]" "$3} END{for (idx=1; idx<=count; idx++) print order[idx] ":" vals[order[idx]]}' kore-top-30s.txt 2>/dev/null
    say "GPU utilization, 30 x 1 s"
    cat gpu-30s.txt
    say "user activity, 30 x 1 s"
    cat user-30s.txt
    for file in sample-main.txt sample-web-*.txt sample-gpu-*.txt; do
      [ -e "$file" ] || continue
      say "stack sample: $file (10 s every 2 ms)"
      sample_summary "$file"
    done
    cat kore.txt
  } > SUMMARY.txt 2>&1

  tar czf "$HERE/out/snapshot-$STAMP.tar.gz" -C "$HERE/out" "snapshot-$STAMP" 2>/dev/null
  echo "$OUT/SUMMARY.txt"
}

record() {
  local duration="${1:-1200}" end cycle stamp vmstat_pid cycle_pids
  end=$(( $(date +%s) + duration ))
  echo "$$" > recorder.pid
  ( while [ "$(date +%s)" -lt "$end" ]; do gpu_line; sleep 1; done ) > gpu.txt 2>&1 &
  ( while [ "$(date +%s)" -lt "$end" ]; do user_line; sleep 1; done ) > user.txt 2>&1 &
  vm_stat 1 > vmstat.txt 2>&1 &
  vmstat_pid=$!
  cycle=0
  while [ "$(date +%s)" -lt "$end" ]; do
    cycle=$((cycle+1))
    resolve_pids
    stamp="$(date +%H%M%S)"
    if [ -z "$MAIN" ]; then
      echo "$stamp Kore not running" >> recorder.log
      sleep 5
      continue
    fi
    cycle_pids=""
    top -l 6 -s 1 $PIDARGS -stats pid,command,cpu,mem,threads,time > "top-$stamp.txt" 2>&1 &
    cycle_pids="$cycle_pids $!"
    ps -Ao %cpu=,rss=,comm= -r | head -12 | awk '{cpu=$1; rss=$2; $1=""; $2=""; parts=split($0,seg,"/"); printf "%6.1f%% %6.0fMB %s\n", cpu, rss/1024, seg[parts]}' > "hogs-$stamp.txt" 2>&1
    sample "$MAIN" 5 5 -file "$OUT/main-$stamp.txt" > /dev/null 2>> recorder.log &
    cycle_pids="$cycle_pids $!"
    for pid in $WEB; do
      sample "$pid" 5 4 -file "$OUT/web-$stamp-$pid.txt" > /dev/null 2>> recorder.log &
      cycle_pids="$cycle_pids $!"
    done
    wait $cycle_pids 2>/dev/null
    gzip -f main-"$stamp".txt web-"$stamp"-*.txt 2>/dev/null
    if [ $((cycle % 8)) -eq 0 ]; then
      tar czf "$HERE/out/record-$STAMP.partial.tmp" -C "$HERE/out" "record-$STAMP" 2>/dev/null && mv -f "$HERE/out/record-$STAMP.partial.tmp" "$HERE/out/record-$STAMP.tar.gz"
    fi
  done
  kill "$vmstat_pid" 2>/dev/null
  wait 2>/dev/null
  date > DONE
  tar czf "$HERE/out/record-$STAMP.partial.tmp" -C "$HERE/out" "record-$STAMP" 2>/dev/null && mv -f "$HERE/out/record-$STAMP.partial.tmp" "$HERE/out/record-$STAMP.tar.gz"
}

case "$MODE" in
  snapshot) snapshot ;;
  record) record "${2:-1200}" ;;
  *) echo "usage: $0 snapshot | record [seconds] | record-detached [seconds]"; exit 2 ;;
esac
