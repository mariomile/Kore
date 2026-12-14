#!/bin/bash
# Design system ratchet (bench/spec/kore-native-design-system.md, section 10):
# counts raw sizes outside KoreNative/Design and fails when the count rises
# above scripts/ds-ratchet.baseline. Lower the baseline when it falls:
#   scripts/ds-ratchet.sh --update
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
count=$(grep -rEo '\.inter\([0-9]|\.font\(\.system\(size:|\.padding\([0-9]|cornerRadius: [0-9]|frame\((min)?[hH]eight: [0-9]|presentationDetents\(\[\.height\(' \
  KoreNative --include='*.swift' | grep -v '^KoreNative/Design/' | wc -l | tr -d ' ')
baseline=$(cat scripts/ds-ratchet.baseline 2>/dev/null || echo 999999)
if [ "${1:-}" = "--update" ]; then
  [ "$count" -le "$baseline" ] || { echo "ds-ratchet: $count is above the baseline $baseline; the baseline only goes down" >&2; exit 1; }
  echo "$count" > scripts/ds-ratchet.baseline
  echo "ds-ratchet: baseline $count"
  exit 0
fi
if [ "$count" -gt "$baseline" ]; then
  echo "ds-ratchet: $count raw sizes outside KoreNative/Design, baseline $baseline. Use the type roles and components." >&2
  exit 1
fi
echo "ds-ratchet: $count (baseline $baseline)"
