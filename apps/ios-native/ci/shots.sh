#!/bin/bash
# The main screens of the app ci built (build/), light and dark, into shots/.
set -euo pipefail
cd "$(dirname "$0")/.."
bundle=app.kore.native.proto
python3 ci/make-vault.py "$PWD/shots-vault"
mkdir -p shots
xcrun simctl install "$DEVICE" "$(find build/Build/Products -name "Kore Native.app" -maxdepth 3 | head -1)"

# shot <name> <seconds to settle> <launch arguments>...
shot() {
  local name="$1" settle="$2"; shift 2
  xcrun simctl terminate "$DEVICE" $bundle 2> /dev/null || true
  xcrun simctl launch "$DEVICE" $bundle -KoreVaultPath "$PWD/shots-vault" "$@"
  sleep "$settle"
  xcrun simctl io "$DEVICE" screenshot "shots/$mode-$name.png"
}

# Each screen from a launch argument: `simctl openurl` raises an "Open in …?"
# alert that stays over every later shot.
for mode in light dark; do
  xcrun simctl ui "$DEVICE" appearance $mode
  for screen in today all tasks chat; do shot $screen 6 -KoreStartURL "korenative://$screen"; done
  shot note 6 -KoreStartURL "korenative://open?path=Projects/Project%20Atlas.md"
  shot search 7 -KoreStartURL "korenative://search?q=atlas"
  # An update not read yet: its toast, what is left once it has gone (12 s),
  # and Settings on a later launch, which it still leads.
  shot update-toast 5 -KoreAnnounceUpdate -kore.whatsNew.lastSeenVersion 0.0.1
  sleep 14
  xcrun simctl io "$DEVICE" screenshot "shots/$mode-update-after.png"
  shot update-settings 6 -KoreStartURL "korenative://settings"
done
