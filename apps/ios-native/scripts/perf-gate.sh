#!/bin/bash
# The "Tutto istantaneo" perf gate for Kore Native (bench/instant.md).
#
#   apps/ios-native/scripts/perf-gate.sh [--lower | --report] [--no-build] [--app <Kore Native.app>] [simulator udid]
#
# --app measures another Release build of the app; --no-build measures the
# last build in build-perf. Budgets hold for the gate's own Release build.
# Builds Release for the simulator, opens the synthetic 5k vault
# (bench/make-bench-vault.py) and measures:
# cold launch, note open (small, 20 KB, 300 KB), global search, one note
# saved, one task ticked, a search while a sync writes 200 notes, scroll and
# typing frames in the 300 KB note and in a table of 600 rows, the longest main-thread stall, memory and
# CPU; a tap into a note until its caret shows, first keyboard and later
# ones, with the share of Kore's own code; then, on a Daily full of saved posts (bench/make-days-vault.py), the
# frames missed swiping between days, scrolling and typing in one: none may
# be. Words begun right under a saved post have a budget of their own: the
# keyboard draws its keys again there. Fails when a median is over its budget
# in bench/perf-budgets.json.
# Over budget once, it measures the last build that passed the gate, then this
# one again, and keeps the better median. Still over, it measures that last
# build a second time: a timing over budget there too, and at most 5% slower
# here, is the Mac and not the build, and passes with both numbers logged.
# --lower sets each budget from the measured median: the
# target where the median meets it, else the median plus the noise allowance
# the budget file names (a rerun on the same build lands within it), and
# writes it only where that is lower: budgets only go down.
# --report measures once and prints the table, whatever it says: for a machine
# the budgets were not measured on (CI, .github/workflows/native-speed.yml).
#
# Run it through scripts/heavy (release-gate.sh does): it holds the machine
# lock for the whole measurement, so nothing else uses the simulator meanwhile.
set -u

lower=0 report=0 build=1 app=""
while [ $# -gt 0 ]; do
  case $1 in
  --lower) lower=1; shift ;;
  --report) report=1; shift ;;
  --no-build) build=0; shift ;;
  --app) app=$2; build=0; shift 2 ;;
  *) break ;;
  esac
done
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
D="${1:-9C39DD6E-A4E2-4167-AF0B-FF90F3026110}"
ID=app.kore.native.proto
work="${TMPDIR:-/tmp}/kore-native-perf"
budgets="$here/bench/perf-budgets.json"
previous="$here/build-previous/Kore Native.app" # kept by release-gate.sh when green
dd="$here/build-perf"
mkdir -p "$work"

say() { echo "perf: $*"; }
now() { perl -MTime::HiRes=time -e 'printf "%.3f", time'; }
app_pid() { xcrun simctl spawn "$D" launchctl list 2>/dev/null | awk '/UIKitApplication:app.kore.native.proto\[/{print $1}' | head -1; }
# Cumulative CPU seconds of a host pid.
cpu_s() { ps -o time= -p "$1" 2>/dev/null | awk -F: '{ if (NF==3) print $1*3600+$2*60+$3; else print $1*60+$2 }'; }
fp_mb() { footprint -p "$1" 2>/dev/null | sed -nE 's/.*[Ff]ootprint: ([0-9.]+) (KB|MB|GB).*/\1 \2/p' | head -1 | awk '{v=$1; if($2=="KB")v/=1024; if($2=="GB")v*=1024; print v}'; }
# The footprint of pid $1 twice a second into $2, until it quits.
watch_memory() { (while kill -0 "$1" 2>/dev/null; do fp_mb "$1"; sleep 0.5; done > "$2" 2>/dev/null &); }
# Waits up to $2 seconds for a line matching $1 in the console after byte $3.
wait_for() {
  for _ in $(seq 1 $(($2 * 4))); do
    tail -c +"$(($3 + 1))" "$console" 2>/dev/null | grep -q "$1" && return 0
    sleep 0.25
  done
  return 1
}
# The app on the simulator is still the one this gate built: another
# session's build installed over it mid-run would make the numbers someone else's.
ours() { cmp -s "$app/Kore Native" "$(xcrun simctl get_app_container "$D" "$ID" 2>/dev/null)/Kore Native"; }
# Hands the running app a korenative:// link through a file it watches
# (PerfBench.watchLinks): `simctl openurl` asks on screen on a fresh simulator.
links="$work/links"
link() { echo "$1" > "$links.new" && mv "$links.new" "$links"; }
size() { wc -c < "$console" | tr -d ' '; }
# The values of `[kore-native] <name> <ms>` lines after byte $2.
values() { tail -c +"$(($2 + 1))" "$console" | sed -nE "s/.*\[kore-native\] $1 ([0-9.]+).*/\1/p"; }

# --- the same device and build every run ------------------------------------
device=$(xcrun simctl list devices | grep "$D" | sed -E 's/^ *([^(]*[^ (]) *\(.*/\1/')
runtime=$(xcrun simctl list devices | awk -v d="$D" '/^-- /{rt=$0} index($0,d){print rt}' | sed 's/-- //; s/ --//')
[ -n "$device" ] || { echo "perf: no simulator $D" >&2; exit 1; }
say "device $device, $runtime, Release"
xcrun simctl boot "$D" 2>/dev/null || true
xcrun simctl bootstatus "$D" -b > /dev/null 2>&1

if [ "$build" = 1 ]; then
  say "build (Release, $dd)"
  (cd "$here" && "$repo/scripts/heavy" xcodebuild -project KoreNative.xcodeproj -scheme KoreNative -configuration Release \
    -destination "id=$D" -derivedDataPath "$dd" CODE_SIGNING_ALLOWED=NO build > "$work/build.log" 2>&1) \
    || { tail -30 "$work/build.log"; echo "perf: build FAILED ($work/build.log)" >&2; exit 1; }
fi
app="${app:-$dd/Build/Products/Release-iphonesimulator/Kore Native.app}"
[ -d "$app" ] || { echo "perf: no app at $app" >&2; exit 1; }

# --- the vault: generated once per version of its scripts ---------------------
key=$(cat "$here/bench/make-bench-vault.py" | shasum | cut -c1-12)
src="$work/vault-$key"
# macOS empties files it has not seen used for three days out of the temporary
# folder and leaves the folders: a vault with holes measures nothing.
if [ "$(find "$src" -name '*.md' 2>/dev/null | wc -l)" -ne 5000 ]; then
  say "vault (5k notes)"
  rm -rf "$work"/vault-*
  mkdir -p "$src"
  python3 "$here/bench/make-bench-vault.py" "$src" > /dev/null
fi
days="$work/days"
rm -rf "$days" && python3 "$here/bench/make-days-vault.py" "$days" || exit 1
small="Projects/$(cd "$src/Projects" && ls | sort | head -1)"

# --- one measurement: launches, then a session --------------------------------
measure() { # measure <out.json>
  local out=$1 V="$work/vault" t0 b pid c0 c1 peak taps
  # Same path and file dates every run: the meaning index the app keeps
  # (Application Support, per vault path and note date) stays valid, so a
  # run measures a vault the app already knows, not its first embedding.
  rm -rf "$V" && cp -Rpc "$src" "$V"
  xcrun simctl terminate "$D" "$ID" 2>/dev/null
  xcrun simctl install "$D" "$app" || { echo "perf: install FAILED" >&2; exit 1; }
  # The app's own settings back to their defaults: a UI test run on this
  # simulator leaves its choices behind (Tasks left on Projects made every
  # note open 300 ms slower), and the budgets hold for a fresh app. The
  # files go, and the simulator's preferences daemon forgets its copy.
  local data prefs
  data="$(xcrun simctl get_app_container "$D" "$ID" data)"
  prefs="$data/Library/Preferences"
  # Launch 0 reads the whole vault into a new index: the first open.
  rm -rf "$data/Library/Application Support/Index"
  rm -f "$prefs/$ID.plist" "$prefs/app.kore.native.opens.plist"
  xcrun simctl spawn "$D" launchctl stop com.apple.cfprefsd.xpc.daemon > /dev/null 2>&1
  console="$work/console.log"
  : > "$work/launch.txt"
  # Launch 0 warms the install and waits for the meaning index to be
  # complete (minutes the first time on a simulator, seconds after); 1 to 5 count.
  for i in 0 1 2 3 4 5; do
    xcrun simctl terminate "$D" "$ID" 2>/dev/null; sleep 2
    : > "$console"
    (xcrun simctl launch --console-pty "$D" "$ID" -KoreVaultPath "$V" -KorePerfBench YES -KoreBenchLinks "$links" > "$console" 2>&1 &)
    wait_for launch_to_list 40 0 && wait_for launch_first_note 10 0 || say "launch $i: no launch line"
    if [ "$i" = 0 ]; then wait_for semantic_index 600 0 || say "meaning index not done"; sleep 2; fi
    sleep 1
    if [ "$i" = 0 ]; then
      echo "first_open $(values launch_to_list 0 | head -1)" >> "$work/launch.txt"
    else
      for m in launch_main launch_first_frame launch_first_note launch_to_list; do echo "$m $(values $m 0 | head -1)"; done >> "$work/launch.txt"
      # With an index already there, "Preparing notes" never shows.
      if grep -q first_read_shown "$console"; then echo "perf: launch $i showed Preparing notes with an index already built" >&2; exit 1; fi
    fi
    pkill -f "simctl launch --console-pty $D $ID" 2>/dev/null
  done
  xcrun simctl terminate "$D" "$ID" 2>/dev/null; sleep 2

  # The session: one launch, every other step through korenative:// links.
  : > "$console"
  (xcrun simctl launch --console-pty "$D" "$ID" -KoreVaultPath "$V" -KorePerfBench YES -KoreBenchLinks "$links" > "$console" 2>&1 &)
  wait_for launch_to_list 40 0 || { echo "perf: session did not launch" >&2; exit 1; }
  sleep 8 # launch passes (tasks, backlinks, meaning index) settle
  pid=$(app_pid)
  fp_mb "$pid" > "$work/mem-idle.txt"
  c0=$(cpu_s "$pid"); sleep 10; c1=$(cpu_s "$pid")
  echo "$c0 $c1" > "$work/cpu-idle.txt"
  watch_memory "$pid" "$work/mem-watch.txt"

  : > "$work/open.txt"
  for i in 1 2 3 4 5; do
    for kind in small 20k 300k; do
      case $kind in small) p=$small ;; 20k) p="Long/Long note 20 KB.md" ;; 300k) p="Long/Long note 300 KB.md" ;; esac
      b=$(size)
      link "korenative://open?path=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$p")"
      wait_for "note_open_frame" 10 "$b" || say "open $kind: no line"
      sleep 1.2
      echo "$kind $(values note_open_frame "$b" | head -1)" >> "$work/open.txt"
    done
  done

  # Scroll and typing in the 300 KB note (open from the last round).
  sleep 1.5
  b=$(size)
  link "korenative://bench?do=scroll&secs=4"
  wait_for "bench_done scroll" 20 "$b" || say "scroll: no result"
  for m in scroll_fps scroll_frame_p95 scroll_frame_max scroll_stall_max; do echo "$m $(values $m "$b" | head -1)"; done > "$work/scroll.txt"
  sleep 1
  b=$(size)
  c0=$(cpu_s "$pid")
  link "korenative://bench?do=type&n=120"
  wait_for "bench_done type" 30 "$b" || say "type: no result"
  c1=$(cpu_s "$pid")
  echo "$c0 $c1" > "$work/cpu-type.txt"
  { for m in type_fps type_frame_p95 type_frame_max type_stall_max; do echo "$m $(values $m "$b" | head -1)"; done
    values keystroke_work "$b" | sed 's/^/keystroke_work /'; } > "$work/type.txt"
  sleep 1.5

  # Global search: the first query opens the sheet and is not counted. Results
  # land on one frame or the next (24 or 38 ms), so it takes 64 for a steady
  # median: with 8 the same build came out on either side of the budget.
  : > "$work/search.txt"
  for q in note $(yes "design metric swift budget layout quiet trust graph" | head -8); do
    b=$(size)
    link "korenative://search?q=$q"
    wait_for "search_results" 10 "$b" || say "search $q: no line"
    sleep 0.5
    [ "$q" = note ] || echo "search $(values search_results "$b" | head -1)" >> "$work/search.txt"
  done

  # One note saved, one task ticked, and searches while 200 notes a sync
  # wrote are read.
  : > "$work/store.txt"
  for what in save tick burst; do
    b=$(size)
    link "korenative://bench?do=$what"
    wait_for "bench_done $what" 60 "$b" || say "store $what: no result"
    for m in note_save task_tick search_quiet search_burst "${what}_stall_max"; do values "$m" "$b" | sed "s/^/$m /"; done >> "$work/store.txt"
    sleep 1
  done

  link "korenative://report"; sleep 1
  peak=$(sort -n "$work/mem-watch.txt" | tail -1)
  pkill -f "simctl launch --console-pty $D $ID" 2>/dev/null
  xcrun simctl terminate "$D" "$ID" 2>/dev/null
  cp "$console" "$work/session-console.log"

  # A table of 600 rows whose words wrap in their columns: opened, scrolled and
  # typed in, in a launch of its own with a memory budget of its own (Mario,
  # 2026-12-23): the session's was measured without it.
  sleep 2
  : > "$console"
  (xcrun simctl launch --console-pty "$D" "$ID" -KoreVaultPath "$V" -KorePerfBench YES -KoreBenchLinks "$links" > "$console" 2>&1 &)
  wait_for launch_to_list 40 0 || { echo "perf: the table did not launch" >&2; exit 1; }
  sleep 8
  pid=$(app_pid)
  watch_memory "$pid" "$work/mem-table.txt"
  # A small note first: what the first note of a launch costs is not the table's.
  b=$(size)
  link "korenative://open?path=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$small")"
  wait_for "note_open_frame" 10 "$b" || say "open before the table: no line"
  sleep 1.2
  b=$(size)
  link "korenative://open?path=Long/Long%20table.md"
  wait_for "note_open_frame" 10 "$b" || say "open table: no line"
  echo "table $(values note_open_frame "$b" | head -1)" >> "$work/open.txt"
  sleep 2.7
  : > "$work/table.txt"
  for what in "scroll&secs=4" "type&n=60"; do
    b=$(size)
    link "korenative://bench?do=$what"
    wait_for "bench_done" 30 "$b" || say "table $what: no result"
    for m in scroll_frame_p95 scroll_stall_max type_frame_p95 type_stall_max; do echo "$m $(values $m "$b" | head -1)"; done >> "$work/table.txt"
    values keystroke_work "$b" | sed 's/^/keystroke_work /' >> "$work/table.txt"
    sleep 1.5
  done
  pkill -f "simctl launch --console-pty $D $ID" 2>/dev/null
  xcrun simctl terminate "$D" "$ID" 2>/dev/null
  cp "$console" "$work/table-console.log"

  # A tap into a note until its caret shows: the first keyboard of a launch,
  # then five more in each of five launches, for a short and the 300 KB note.
  # A later keyboard takes about 30 or about 110 ms, and Kore's part of it 0.5
  # to 0.7: with two in three launches the same build came out on either side.
  # The first keyboard takes 200 to 320 ms and there is one a launch: with five
  # launches 0.3.35 alone gave 292, then 240 (2026-12-20). So 15 launches more,
  # for the first keyboard only.
  say "first keyboard: 20 launches a note (with 5, one build went from 292 to 240 ms)"
  : > "$work/focus.txt"
  for kind in Small 300k; do
    case $kind in Small) p=$small ;; 300k) p="Long/Long note 300 KB.md" ;; esac
    for i in $(seq 1 20); do
      [ "$i" -le 5 ] && taps="First Warm Warm Warm Warm Warm" || taps=First
      sleep 2
      : > "$console"
      (xcrun simctl launch --console-pty "$D" "$ID" -KoreVaultPath "$V" -KorePerfBench YES -KoreBenchLinks "$links" > "$console" 2>&1 &)
      wait_for launch_to_list 40 0 || { echo "perf: focus did not launch" >&2; exit 1; }
      sleep 8
      link "korenative://open?path=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$p")"
      wait_for "note_open_frame" 10 0 || say "focus $kind: no open"
      for n in $taps; do
        sleep 1.5
        b=$(size)
        link "korenative://bench?do=focus"
        wait_for "bench_done focus" 20 "$b" || say "focus $kind: no result"
        echo "focus$kind$n $(values focus_ready "$b" | head -1)" >> "$work/focus.txt"
        echo "focus$kind${n}Ours $(values focus_ours "$b" | head -1)" >> "$work/focus.txt"
      done
      pkill -f "simctl launch --console-pty $D $ID" 2>/dev/null
      xcrun simctl terminate "$D" "$ID" 2>/dev/null
    done
  done

  # Daily, at full frame rate: three rounds, the median counts.
  sleep 2
  : > "$console"; : > "$work/daily.txt"
  rm -rf "$V" && cp -Rpc "$days" "$V"
  (xcrun simctl launch --console-pty "$D" "$ID" -KoreVaultPath "$V" -KorePerfBench YES -KoreBenchLinks "$links" > "$console" 2>&1 &)
  wait_for launch_to_list 40 0 || { echo "perf: Daily did not launch" >&2; exit 1; }
  sleep 8
  for i in 1 2 3; do
    for what in "days&n=12" "scroll&secs=4" "type&n=60" "type&n=60&under=post"; do
      b=$(size)
      name=""; case "$what" in *under=post) name="post_" ;; esac
      link "korenative://bench?do=$what"
      wait_for "bench_done" 30 "$b" || say "daily $what: no result"
      tail -c +"$((b + 1))" "$console" | tr -d '\r' | sed -nE 's/.*\[kore-native\] ((days|scroll|type)_(dropped|stall_max)) ([0-9.]+).*/'"$name"'\1 \4/p' >> "$work/daily.txt"
      sleep 1.5
    done
  done
  pkill -f "simctl launch --console-pty $D $ID" 2>/dev/null
  xcrun simctl terminate "$D" "$ID" 2>/dev/null
  cp "$console" "$work/daily-console.log"
  ours || { say "another build was installed over this one during the run"; return 2; }
  if plutil -extract kore.tasks.view raw "$prefs/$ID.plist" > /dev/null 2>&1; then
    say "the app's settings were not fresh (kore.tasks.view is set)"; return 2
  fi

  python3 - "$work" "$out" "$peak" <<'PY'
import json, statistics, sys
work, out, peak = sys.argv[1], sys.argv[2], sys.argv[3]
def rows(name):
    vals = {}
    for line in open(f"{work}/{name}"):
        parts = line.split()
        if len(parts) == 2:
            vals.setdefault(parts[0], []).append(float(parts[1]))
    return vals
med = lambda v: statistics.median(v) if v else None
launch, opens, scroll, typ, table, search, daily, focus, store = (rows(n) for n in ("launch.txt", "open.txt", "scroll.txt", "type.txt", "table.txt", "search.txt", "daily.txt", "focus.txt", "store.txt"))
quiet, busy = med(store.get("search_quiet", [])), med(store.get("search_burst", []))
c0, c1 = map(float, open(f"{work}/cpu-idle.txt").read().split())
t0, t1 = map(float, open(f"{work}/cpu-type.txt").read().split())
def p95(v):
    v = sorted(v)
    return v[min(len(v) - 1, int(len(v) * 0.95))] if v else None
after = [f - m for f, m in zip(launch.get("launch_first_frame", []), launch.get("launch_main", []))]
m = {
    "launchFirstFrame": med(launch.get("launch_first_frame", [])),
    "launchAfterMain": med(after),
    "launchInteractive": med(launch.get("launch_first_note", [])),
    "launchList": med(launch.get("launch_to_list", [])),
    "firstOpen": med(launch.get("first_open", [])),
    "noteOpenSmall": med(opens.get("small", [])),
    "noteOpen20k": med(opens.get("20k", [])),
    "noteOpen300k": med(opens.get("300k", [])),
    "search": med(search.get("search", [])),
    "noteSave": med(store.get("note_save", [])),
    "taskTick": med(store.get("task_tick", [])),
    "searchInSync": busy / quiet if busy and quiet else None,
    "storeStallMax": max((max(v) for k, v in store.items() if k.endswith("_stall_max")), default=None),
    "scrollFrameP95": med(scroll.get("scroll_frame_p95", [])),
    "scrollStallMax": med(scroll.get("scroll_stall_max", [])),
    "typeFrameP95": med(typ.get("type_frame_p95", [])),
    "typeStallMax": med(typ.get("type_stall_max", [])),
    "keystrokeWorkP95": p95(typ.get("keystroke_work", [])),
    "noteOpenTable": med(opens.get("table", [])),
    "tableScrollP95": med(table.get("scroll_frame_p95", [])),
    "tableScrollStallMax": med(table.get("scroll_stall_max", [])),
    "tableTypeP95": med(table.get("type_frame_p95", [])),
    "tableTypeStallMax": med(table.get("type_stall_max", [])),
    "tableKeystrokeP95": p95(table.get("keystroke_work", [])),
    "dailySwipeDropped": med(daily.get("days_dropped", [])),
    "dailyScrollDropped": med(daily.get("scroll_dropped", [])),
    "dailyTypeDropped": med(daily.get("type_dropped", [])),
    "dailyPostTypeDropped": med(daily.get("post_type_dropped", [])),
    "memoryIdleMb": float(open(f"{work}/mem-idle.txt").read() or 0) or None,
    "memoryPeakMb": float(peak) if peak else None,
    "memoryTablePeakMb": max((float(line) for line in open(f"{work}/mem-table.txt") if line.strip()), default=None),
    "cpuIdlePct": (c1 - c0) / 10 * 100,
    "cpuTypingSeconds": t1 - t0,
    **{name: med(values) for name, values in focus.items()},
}
extra = {"scrollFps": med(scroll.get("scroll_fps", [])), "typeFps": med(typ.get("type_fps", [])),
         "samples": {"launch": launch, "open": opens, "search": search, "daily": daily, "focus": focus, "store": store}}
json.dump({"metrics": m, "extra": extra}, open(out, "w"), indent=1)
PY
}

# --- compare with the budgets ---------------------------------------------------
compare() { # compare <attempt.json>... ; exit 0 when every best median is in budget
  python3 - "$budgets" "$lower" "$@" <<'PY'
import json, math, sys
budgets_path, lower, attempts = sys.argv[1], sys.argv[2] == "1", [json.load(open(p)) for p in sys.argv[3:]]
budgets = json.load(open(budgets_path))
over, changed = [], False
print("| Metric | Medians | Budget | Target | |")
print("|---|---|---|---|---|")
for name, b in budgets["metrics"].items():
    vals = [a["metrics"].get(name) for a in attempts]
    vals = [v for v in vals if v is not None]
    best = min(vals) if vals else None
    ok = best is not None and best <= b["budget"]
    unit = b.get("unit", "ms")
    shown = " → ".join(f"{v:.1f}" for v in vals) or "none"
    print(f"| {b['label']} | {shown} {unit} | {b['budget']} | {b.get('target', '')} | {'ok' if ok else '**over budget**'} |")
    if not ok:
        over.append(name)
    if lower and best is not None:
        target = b.get("target")
        if target is not None and best <= target:
            new = target
        else:
            new = math.ceil(best * (1 + budgets["noise"]) * 10) / 10
        if new < b["budget"]:
            b["budget"] = new
            changed = True
if lower and changed:
    json.dump(budgets, open(budgets_path, "w"), indent=2)
    open(budgets_path, "a").write("\n")
    print("budgets lowered in", budgets_path)
if over:
    print("over budget:", ", ".join(over))
sys.exit(1 if over else 0)
PY
}

# Every metric over its budget is a timing, is over it in the last green build
# too, and is at most 5% slower here than there: the Mac is slow, not this
# build (Mario, 2026-12-16; one build varies more than that between runs).
beside() { # beside <new 1> <new 2> <previous 1> <previous 2>
  python3 - "$budgets" "$@" <<'PY'
import json, sys
metrics = json.load(open(sys.argv[1]))["metrics"]
runs = [json.load(open(p))["metrics"] for p in sys.argv[2:]]
def best(pair, name):
    vals = [m[name] for m in pair if m.get(name) is not None]
    return min(vals) if vals else None
failed = False
for name, b in metrics.items():
    new, old, budget = best(runs[:2], name), best(runs[2:], name), b["budget"]
    if new is not None and new <= budget:
        continue
    ok = not name.startswith("memory") and None not in (new, old) and old > budget and new <= old * 1.05
    failed |= not ok
    show = lambda v: "none" if v is None else f"{v:.1f}"
    print(f"| {b['label']} | new {show(new)}, last green {show(old)} | {budget} | {'slow Mac, within 5% of the last green build' if ok else '**REGRESSION**'} |")
sys.exit(1 if failed else 0)
PY
}

started=$(now)
# measure_clean <out.json>: measure, again (twice at most) when the run was not clean.
measure_clean() {
  for _ in 1 2 3; do measure "$1" && return 0; done
  echo "perf: three runs in a row were not clean (another build installed, or settings not fresh)" >&2; exit 1
}
say "measure (attempt 1)"
measure_clean "$work/attempt1.json"
if compare "$work/attempt1.json" > "$work/table.txt" || { [ "$report" = 1 ] && [ -s "$work/table.txt" ]; }; then
  cat "$work/table.txt"
else
  # The last build that passed the gate takes turns with this one, so a Mac
  # that speeds up or slows down meanwhile does it to both.
  new=$app
  beside_previous() { # beside_previous <out.json>
    [ -d "$previous" ] || return 0
    say "measuring the last green build beside it"
    app=$previous; measure_clean "$1"; app=$new
  }
  beside_previous "$work/previous1.json"
  say "over budget; measuring once more"
  measure_clean "$work/attempt2.json"
  compare "$work/attempt1.json" "$work/attempt2.json" > "$work/table.txt"; status=$?
  cat "$work/table.txt"
  if [ "$status" != 0 ] && [ -d "$previous" ]; then
    beside_previous "$work/previous2.json"
    beside "$work/attempt1.json" "$work/attempt2.json" "$work/previous1.json" "$work/previous2.json"; status=$?
  fi
  [ "$status" = 0 ] || { say "FAILED ($(python3 -c "print(round($(now)-$started))") s, raw in $work)"; exit 1; }
fi
say "$([ "$report" = 1 ] && echo reported || echo green) in $(python3 -c "print(round($(now)-$started))") s (raw in $work)"
