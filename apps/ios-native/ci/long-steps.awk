#!/usr/bin/awk -f
# Where a flow stood still: every step of an xcodebuild log that took 30
# seconds or more, with its test. Same test, 25 seconds or 7 minutes: the
# verdict says only that it passed.
#
#   long-steps.awk <xcodebuild log>...
/^Test Case .* started/ { test = $4; sub(/\].*/, "", test); step = ""; next }
/^ +t = +[0-9.]+s/ || /^Test Case .*\([0-9.]+ seconds\)/ {
  match($0, /= +[0-9.]+s|\([0-9.]+ seconds/)
  now = substr($0, RSTART + 1, RLENGTH) + 0
  if (step != "" && now - since >= 30) printf "STILL %.0f s in %s: %s\n", now - since, test, step
  since = now
  step = substr($0, RSTART + RLENGTH)
  sub(/^ +/, "", step)
}
