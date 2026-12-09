#!/bin/sh
# Uploads Kore Native to TestFlight (internal testing, app.kore.native.proto).
#
#   apps/ios-native/scripts/testflight.sh 0.2.0
#
# Every upload raises the marketing version (the argument, higher than the
# last one) and takes a UTC date-based build number like the Tauri TestFlight
# workflow (`date -u +%Y%m%d%H%M`), so each build is higher than every earlier
# one (including 202612061630) and testers get it as an automatic update.
# App, widget and share extension share both values (project.yml).
# Needs Xcode signed in to the team's Apple Account.
set -eu

version="${1:?usage: testflight.sh <marketing version, e.g. 0.2.0>}"
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
build="$(date -u +%Y%m%d%H%M)"
out="${TMPDIR:-/tmp}/kore-native-$build"

# Every build says what it adds: the version's CHANGELOG.md section is the
# in-app What's new and the TestFlight "What to Test" text.
notes="$(awk -v v="## $version" '$0==v{on=1;next} /^## /{on=0} on && /^- /' "$here/CHANGELOG.md")"
[ -n "$notes" ] || { echo "error: apps/ios-native/CHANGELOG.md has no '## $version' section with '- ' lines" >&2; exit 1; }

cd "$here"
sed -i '' "s/^    MARKETING_VERSION: '.*'/    MARKETING_VERSION: '$version'/; s/^    CURRENT_PROJECT_VERSION: '.*'/    CURRENT_PROJECT_VERSION: '$build'/" project.yml
xcodegen -q
echo "Kore Native $version ($build)"

cd "$repo"
scripts/heavy xcodebuild -project apps/ios-native/KoreNative.xcodeproj -scheme KoreNative \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath apps/ios-native/build-device -archivePath "$out/KoreNative.xcarchive" \
  -allowProvisioningUpdates CODE_SIGNING_ALLOWED=NO archive

app="$(ls -d "$out"/KoreNative.xcarchive/Products/Applications/*.app)"
for plist in "$app/Info.plist" "$app/PlugIns/KoreWidgets.appex/Info.plist" "$app/PlugIns/KoreShare.appex/Info.plist"; do
  got="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist") ($(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$plist"))"
  [ "$got" = "$version ($build)" ] || { echo "error: $plist is $got, expected $version ($build)" >&2; exit 1; }
done

scripts/heavy xcodebuild -exportArchive -archivePath "$out/KoreNative.xcarchive" \
  -exportOptionsPlist apps/ios-native/scripts/export-upload.plist -exportPath "$out/export" \
  -allowProvisioningUpdates
printf '%s\n' "$notes" > "$out/what-to-test.txt"
echo "Uploaded Kore Native $version ($build). Commit apps/ios-native/project.yml."
echo "What to Test (App Store Connect, TestFlight, build $build, Test Details): $out/what-to-test.txt"
printf '%s\n' "$notes"
