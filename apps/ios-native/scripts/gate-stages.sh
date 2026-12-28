# shellcheck shell=sh
# Sourced by release-gate.sh and e2e-gate.sh, which set `here` and `work`: a
# gate that was stopped, or went red, goes on from its green stages when it is
# started again on exactly the same code. Any change of the code voids them.

# open_stages: the record in $work, begun again, logs and shots included, when
# the code is another one.
open_stages() {
  code="$("$here/scripts/gate-stamp.sh")"
  [ "$(head -1 "$work/stages" 2>/dev/null)" = "$code" ] || rm -rf "$work"
  mkdir -p "$work/shots"
  [ -f "$work/stages" ] || echo "$code" > "$work/stages"
}

# stage_green <name>: true when it already passed on this code.
stage_green() {
  sed 1d "$work/stages" | grep -qxF "$1" || return 1
  echo "gate: $1 already green on this code"
}

# end_stage <name>: records a pass, unless the code changed under it.
end_stage() {
  [ "$("$here/scripts/gate-stamp.sh")" = "$code" ] || { echo "gate: the code changed during $1: start again" >&2; exit 1; }
  echo "$1" >> "$work/stages"
}
