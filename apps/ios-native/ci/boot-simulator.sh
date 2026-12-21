#!/bin/bash
# Boots one iPhone simulator on $RUNTIME (ci/generate.sh) and exports its id
# as DEVICE to $GITHUB_ENV.
set -euo pipefail
device=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [phone for phone in json.load(sys.stdin)["devices"].get(sys.argv[1], []) if phone["name"].startswith("iPhone")]
print(([phone for phone in phones if phone["name"] == "iPhone 17 Pro"] or phones)[-1]["udid"])' "$RUNTIME")
echo "DEVICE=$device" >> "$GITHUB_ENV"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
