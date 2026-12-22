#!/bin/bash
# Picks the newest Xcode that has a simulator runtime for its own SDK and for
# the phone of ci/boot-simulator.sh (iPhone Duo has runtimes of its own), then
# generates KoreNative.xcodeproj for the simulator: no iCloud, only the App
# Group. The app targets iOS 27; where the newest SDK is iOS 26 it is built
# with stand-ins for the iOS 27 intents and without the widget.
# Exports RUNTIME (the simulator runtime) to $GITHUB_ENV.
set -euo pipefail
cd "$(dirname "$0")/.."

for xcode in $(ls -d /Applications/Xcode*.app | sort -Vr); do
  sdk=$(DEVELOPER_DIR="$xcode/Contents/Developer" xcrun --sdk iphonesimulator --show-sdk-version 2> /dev/null) || continue
  runtime=$(xcrun simctl list runtimes -j | python3 -c '
import json, sys
short = lambda version: ".".join(version.split(".")[:2])
found = [runtime["identifier"] for runtime in json.load(sys.stdin)["runtimes"]
         if runtime.get("platform") == "iOS" and runtime["isAvailable"] and short(runtime["version"]) == short(sys.argv[1])
         and any(phone["name"] == "iPhone 17 Pro" for phone in runtime["supportedDeviceTypes"])]
print(found[-1] if found else "")' "$sdk")
  [ -n "$runtime" ] && break
done
[ -n "${runtime:-}" ] || { echo "::error::no Xcode here has a simulator runtime for its SDK"; exit 1; }
sudo xcode-select -s "$xcode"
echo "$xcode, iOS $sdk SDK, $runtime"
echo "RUNTIME=$runtime" >> "$GITHUB_ENV"

if [ "${sdk%%.*}" -lt 27 ]; then
  echo "::warning::iOS $sdk SDK: stand-ins for the iOS 27 intents, no widget"
  rm KoreNative/Intents/NoteEntities.swift KoreNative/Intents/NoteIntents.swift KoreNative/App/KoreShortcuts.swift
  cp ci/IOS26Stubs.swift KoreNative/Intents/
  sed -i '' -E "s/iOS: ['\"]27\.0['\"]/iOS: '${sdk%%.*}.0'/; /^      - target: KoreWidgets$/d" project.yml
fi
for entitlements in KoreNative/KoreNative.entitlements KoreShare/KoreShare.entitlements; do
  for key in icloud-container-identifiers icloud-services ubiquity-container-identifiers; do
    /usr/libexec/PlistBuddy -c "Delete :com.apple.developer.$key" "$entitlements" 2> /dev/null || true
  done
done
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
xcodegen
