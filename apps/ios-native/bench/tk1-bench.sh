#!/bin/bash
# The TextKit 1 engine against the editor of today (TextKit 2), on the same
# build, simulator and 5,000-line note (bench/make-tk1-vault.py):
#
#   apps/ios-native/bench/tk1-bench.sh <Kore Native.app> <simulator udid> <out dir> [rounds]
#
# Each round launches the app once per engine (`-KoreTK1 YES` or not, the
# engines in turn so the machine's drift hits both), opens the long note five
# times, scrolls it for 4 s and types 120 characters in its middle, through
# the app's own bench drivers (Perf/PerfBench.swift). The first round of each
# engine also records the scroll as a video. Writes <out>/tk1-bench.json and
# <out>/tk1-bench.md (medians per engine). On Mario's Mac run it through
# scripts/heavy; in CI as it is.
set -u
app=$1 D=$2 out=$3 rounds=${4:-3}
here="$(cd "$(dirname "$0")/.." && pwd)"
ID=app.kore.native.proto
mkdir -p "$out"
work=$(mktemp -d)
console="$work/console.log"
say() { echo "tk1-bench: $*"; }
size() { wc -c < "$console" | tr -d ' '; }
wait_for() { # pattern, seconds, from byte
  for _ in $(seq 1 $(($2 * 4))); do
    tail -c +"$(($3 + 1))" "$console" 2>/dev/null | grep -q "$1" && return 0
    sleep 0.25
  done
  return 1
}
values() { tail -c +"$(($2 + 1))" "$console" | tr -d '\r' | sed -nE "s/.*\[kore-native\] $1 ([0-9.]+).*/\1/p"; }
# What the simulator shows, into the log as a small base64 JPEG (CI
# artifacts can't always be fetched): `tk1-bench-shot <name> <base64>`.
shot() {
  xcrun simctl io "$D" screenshot --type=jpeg "$work/$1.jpg" > /dev/null 2>&1 || return
  sips -Z 360 -s formatOptions 40 "$work/$1.jpg" > /dev/null 2>&1
  echo "tk1-bench-shot $1 $(base64 < "$work/$1.jpg" | tr -d '\n')"
}
# A link for the app, through its bench inbox (PerfBench.watchLinks): a
# simulator asks before it opens a `simctl openurl` link.
links="$work/links"
link() { printf '%s\n' "$1" > "$links.new" && mv "$links.new" "$links"; }
open_note() { link "korenative://open?path=$(python3 -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1]))' "$1")"; }

python3 "$here/bench/make-tk1-vault.py" "$work/source" || exit 1
xcrun simctl boot "$D" 2>/dev/null || true
xcrun simctl bootstatus "$D" -b > /dev/null 2>&1
xcrun simctl install "$D" "$app" || { echo "tk1-bench: install FAILED" >&2; exit 1; }
: > "$work/rows.txt"

for round in $(seq 1 "$rounds"); do
  for engine in tk2 tk1; do
    V="$work/vault"
    rm -rf "$V" && cp -R "$work/source" "$V"
    flag=(); [ "$engine" = tk1 ] && flag=(-KoreTK1 YES)
    xcrun simctl terminate "$D" "$ID" 2>/dev/null; sleep 2
    : > "$console"
    (xcrun simctl launch --console-pty "$D" "$ID" -KoreVaultPath "$V" -KorePerfBench YES -KoreBenchLinks "$links" ${flag[@]+"${flag[@]}"} > "$console" 2>&1 &)
    wait_for launch_to_list 60 0 || { say "$engine round $round: no launch"; tail -40 "$console" | sed "s/^/$engine console: /"; continue; }
    sleep 6
    for i in 1 2 3 4 5; do
      open_note "Small.md"; sleep 1.5
      b=$(size)
      open_note "Long/Five thousand lines.md"
      wait_for note_open_frame 15 "$b" || { say "$engine open $i: no line"; [ "$i" = 1 ] && { tail -40 "$console" | sed "s/^/$engine console: /"; shot "$engine-open"; }; }
      sleep 1.5
      echo "$engine open $(values note_open_frame "$b" | head -1)" >> "$work/rows.txt"
    done
    sleep 1
    video=""
    if [ "$round" = 1 ]; then
      video="$out/scroll-$engine.mp4"
      (xcrun simctl io "$D" recordVideo --codec h264 --force "$video" > /dev/null 2>&1 &)
      sleep 1.5
    fi
    b=$(size)
    link "korenative://bench?do=scroll&secs=4"
    # Where the main thread spends the scroll, once per engine: the top of
    # the heaviest stacks, into the log.
    if [ "$round" = 1 ]; then
      pid=$(pgrep -f "Kore Native.app/Kore Native" | head -1)
      echo "tk1-bench: $engine sample pid ${pid:-none}"
      [ -n "$pid" ] && (sleep 0.5; sample "$pid" 3 -mayDie -file "$out/sample-$engine.txt" > "$out/sample-$engine.err" 2>&1;
        echo "tk1-bench: $engine sample, heaviest frames ($(wc -l < "$out/sample-$engine.txt" 2>/dev/null) lines):"
        sed 's/^/  sample-err: /' "$out/sample-$engine.err" | head -5
        awk '/^Call graph:/{f=1;next} /^Total number in stack/{exit} f{print "  graph: " $0}' "$out/sample-$engine.txt" | cut -c1-170 | head -70
        awk '/^Sort by top of stack/{f=1;next} /^Binary Images/{exit} f&&NF{print "  top: " $0}' "$out/sample-$engine.txt" | head -25
        grep -E "NSLayoutManager|_NSGlyph|NSTypesetter|KoreLayout|MarkdownStyler|PageFill|PageHeights|NoteTextView|NSTextLayout|NSTextContainer" "$out/sample-$engine.txt" | sed -E 's/^[ +!:|]*//' | sort -rn | awk '!seen[$2 $3]++' | head -40 | cut -c1-160 | sed 's/^/  tree: /') &
    fi
    wait_for "bench_done scroll" 30 "$b" || say "$engine scroll: no result"
    for m in scroll_fps scroll_frame_p95 scroll_frame_max scroll_dropped scroll_stall_max; do
      echo "$engine $m $(values $m "$b" | head -1)" >> "$work/rows.txt"
    done
    if [ -n "$video" ]; then sleep 0.5; pkill -INT -f "simctl io $D recordVideo" 2>/dev/null; sleep 2; fi
    sleep 1
    b=$(size)
    link "korenative://bench?do=type&n=120"
    wait_for "bench_done type" 60 "$b" || say "$engine type: no result"
    for m in type_frame_p95 type_frame_max type_dropped type_stall_max; do
      echo "$engine $m $(values $m "$b" | head -1)" >> "$work/rows.txt"
    done
    values keystroke_work "$b" | sed "s/^/$engine keystroke_work /" >> "$work/rows.txt"
    grep -E "Fatal error|EXC_|crash" "$console" | head -5 | sed "s/^/$engine console: /"
    cp "$console" "$out/console-$engine-$round.log"
    pkill -f "simctl launch --console-pty $D $ID" 2>/dev/null
    xcrun simctl terminate "$D" "$ID" 2>/dev/null
  done
done

python3 - "$work/rows.txt" "$out" <<'PY'
import json, statistics, sys
rows, out = sys.argv[1], sys.argv[2]
vals = {}
for line in open(rows):
    p = line.split()
    if len(p) == 3:
        try: vals.setdefault(p[0], {}).setdefault(p[1], []).append(float(p[2]))
        except ValueError: pass
def p95(v):
    s = sorted(v); return s[min(len(s) - 1, int(len(s) * 0.95))] if s else None
med = lambda v: statistics.median(v) if v else None
names = [("open", "Note open, 5,000 lines (ms)", med), ("keystroke_work", "Keystroke work p95 (ms)", p95),
         ("type_frame_p95", "Typing frame p95 (ms)", med), ("type_stall_max", "Typing longest stall (ms)", med),
         ("scroll_frame_p95", "Scroll frame p95 (ms)", med), ("scroll_dropped", "Scroll dropped frames", med),
         ("scroll_stall_max", "Scroll longest stall (ms)", med), ("scroll_fps", "Scroll fps", med)]
result = {e: {n: f(vals.get(e, {}).get(n, [])) for n, _, f in names} for e in ("tk2", "tk1")}
json.dump({"medians": result, "raw": vals}, open(f"{out}/tk1-bench.json", "w"), indent=1)
fmt = lambda x: "n/a" if x is None else f"{x:.1f}"
md = ["| | TextKit 2 (today) | TextKit 1 (new) |", "|---|---:|---:|"]
md += [f"| {label} | {fmt(result['tk2'][n])} | {fmt(result['tk1'][n])} |" for n, label, _ in names]
open(f"{out}/tk1-bench.md", "w").write("\n".join(md) + "\n")
print("\n".join(md))
PY
rm -rf "$work"
