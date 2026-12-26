#!/bin/bash
# Boots a new iPhone 17 Pro on $RUNTIME (ci/generate.sh) and exports its id as
# DEVICE to $GITHUB_ENV. Always that phone: flows such as BlockTests tap at
# points of its screen, so a runner's own pick (iPhone Duo once) fails them.
set -euo pipefail
device=$(xcrun simctl create "Kore CI" "iPhone 17 Pro" "$RUNTIME")
echo "DEVICE=$device" >> "$GITHUB_ENV"
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl status_bar "$device" override --time 9:41 --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
# A new phone covers its first keyboard with a page about sliding to type.
xcrun simctl spawn "$device" defaults write com.apple.keyboard.preferences DidShowContinuousPathIntroduction -bool true
