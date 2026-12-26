#!/bin/bash
# run.sh <label> <command that runs the probe...>
label=$1; shift
for name in empty one-nul newline junk header half no-pages good; do
  for how in data url missing cg-url cg-data string page-0 page-minus-1; do
    out=$("$@" "$name" "$how" 2>&1); code=$?
    printf 'PROBE %-4s %-9s %-13s exit=%-4s %s\n' "$label" "$name" "$how" "$code" "$(echo "$out" | grep -E 'answer:|Fatal|terminat|reason|rror' | head -2 | cut -c1-220 | tr '\n' ' ')"
  done
done
exit 0
