# shellcheck shell=sh
# Sourced by the gates, which set `here`, `udid` and `work`. A gate that was
# stopped, or went red, goes on from its green stages when it is started again
# on the same code, simulator and Xcode. A green gate keeps none: started once
# more, it checks everything.
#
# A gate can also be shared out. GATE_PART=<part> runs that part alone and
# stamps nothing: the cloud Macs take units, light and dark (`inputs[gate]` of
# ios-native-proto.yml), the Mac the budgets were measured on takes speed. A
# gate started with no part takes what the cloud passed on this very commit as
# done and does the rest.

part_stages() {
  case "$1" in
    units) printf '%s\n' unit testRandomEditSequences testRandomEditSequencesSecondHalf ;;
    light) printf '%s\n' 'screens light' editor 'e2e light' ;;
    dark) printf '%s\n' 'screens dark' 'e2e dark' ;;
    speed) echo perf ;;
    *) echo "gate: no part named $1" >&2; exit 1 ;;
  esac
}

checked_code() { echo "$("$here/scripts/gate-stamp.sh") $udid $(xcodebuild -version | tr '\n' ' ')"; }

# open_stages: the record in $work, begun again, logs and shots included, when
# the code is another one.
open_stages() {
  [ -z "${GATE_PART:-}" ] || mine="$(part_stages "$GATE_PART")"
  code="$(checked_code)"
  [ "$(head -1 "$work/stages" 2>/dev/null)" = "$code" ] || rm -rf "$work"
  mkdir -p "$work/shots"
  [ -f "$work/stages" ] || echo "$code" > "$work/stages"
  [ -z "${GATE_PART:-}" ] || return 0
  for part in $("$here/scripts/cloud-gate.sh"); do
    echo "gate: $part passed in the cloud on this commit"
    part_stages "$part" >> "$work/stages"
  done
}

# stage_green <name>: true when this run has nothing to do for it: it already
# passed on this code, or it is another part's.
stage_green() {
  [ -z "${GATE_PART:-}" ] || printf '%s\n' "$mine" | grep -qxF "$1" || return 0
  sed 1d "$work/stages" | grep -qxF "$1" || return 1
  echo "gate: $1 already green on this code"
}

# end_stage <name>: records a pass, unless the code changed under it.
end_stage() {
  [ "$(checked_code)" = "$code" ] || { echo "gate: the code changed during $1: start again" >&2; exit 1; }
  echo "$1" >> "$work/stages"
}

# part_ends: a part stops here, short of the stamp only a whole gate writes.
part_ends() {
  [ -n "${GATE_PART:-}" ] || return 0
  echo "gate: part $GATE_PART green"
  exit 0
}

close_stages() { rm "$work/stages"; }
