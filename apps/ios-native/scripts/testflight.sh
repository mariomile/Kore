#!/bin/bash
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

# One toolchain for every run (macos-app-skills build): the Xcode in
# /Applications unless DEVELOPER_DIR names another, checked before any work,
# and logged so a result says which Xcode made it.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
[ -d "$DEVELOPER_DIR" ] || { echo "no Xcode at $DEVELOPER_DIR: set DEVELOPER_DIR" >&2; exit 1; }
echo "toolchain: $(xcodebuild -version | tr '\n' ' ')"

version="${1:?usage: testflight.sh <marketing version, e.g. 0.2.0>}"
here="$(cd "$(dirname "$0")/.." && pwd)"
repo="$(cd "$here/../.." && pwd)"
build="$(date -u +%Y%m%d%H%M)"
out="${TMPDIR:-/tmp}/kore-native-$build"

# Every build says what it adds: the version's CHANGELOG.md section is the
# in-app What's new and the TestFlight "What to Test" text. Its shape is the
# one the app reads: `## <version> (<YYYY-MM-DD>)`, then `### New`,
# `### Faster` or `### Fixed` groups of "- " lines, and nothing else.
# A line `- **[Icon] Title:** one line` leads the app's page with that Kore
# icon and title; the TestFlight text drops the marks.
section="$(awk -v v="$version" 'index($0, "## " v " (")==1{on=1;print;next} /^## /{on=0} on' "$here/CHANGELOG.md")"
[ -n "$section" ] || { echo "error: apps/ios-native/CHANGELOG.md has no '## $version (YYYY-MM-DD)' section" >&2; exit 1; }
printf '%s\n' "$section" | head -1 | grep -Eq "^## $version \([0-9]{4}-[0-9]{2}-[0-9]{2}\)$" || { echo "error: the heading must read '## $version (YYYY-MM-DD)'" >&2; exit 1; }
stray="$(printf '%s\n' "$section" | tail -n +2 | grep -Ev '^(### (New|Faster|Fixed)|- .+)?$' || true)"
[ -z "$stray" ] || { printf 'error: %s section has lines outside ### New, Faster or Fixed groups of "- " lines:\n%s\n' "$version" "$stray" >&2; exit 1; }
while IFS= read -r line; do
  icon="$(printf '%s\n' "$line" | sed -nE 's/^- \*\*\[([A-Za-z0-9]+)\] [A-Z][^*]*:\*\* .+$/\1/p')"
  [ -n "$icon" ] || { printf 'error: a "- **" line must read "- **[Icon] Title:** one line", the title with a capital:\n%s\n' "$line" >&2; exit 1; }
  [ -d "$here/KoreNative/Resources/Icons.xcassets/$icon.imageset" ] || { echo "error: no Kore icon named $icon" >&2; exit 1; }
done < <(printf '%s\n' "$section" | grep -E '^- \*\*' || true)
printf '%s\n' "$section" | grep -Eq '^- \*\*' || echo "warning: $version has no titled line, so What's new opens on a plain list" >&2
notes="$(printf '%s\n' "$section" | awk '/^### /{g=substr($0,5);next} /^- /{line=substr($0,3); if (line ~ /^\*\*/) { sub(/^\*\*(\[[A-Za-z0-9]+\] *)?/,"",line); sub(/:\*\*/,":",line) } print g ": " line}')"
[ -n "$notes" ] || { echo "error: the $version section has no '- ' lines under ### New, Faster or Fixed" >&2; exit 1; }
printf '%s\n' "$section" | awk '/^- /&&!g{bad=1} /^### /{g=1} END{exit bad}' || { echo "error: a '- ' line in $version sits above its ### group" >&2; exit 1; }

# Nothing ships that a gate did not pass on exactly this code
# (bench/release-gate.md): the full gate, or the quick gate within 24 hours
# of a full pass on a commit this one grows from.
code="$("$here/scripts/gate-stamp.sh")"
if [ -f "$here/build-gate.stamp" ] && [ "$(cat "$here/build-gate.stamp")" = "$code" ]; then
  echo "gate: full pass on this code"
elif [ -f "$here/build-quick.stamp" ] && [ "$(cat "$here/build-quick.stamp")" = "$code" ] && [ -f "$here/build-gate.full" ] \
  && read -r full at < "$here/build-gate.full" && git -C "$here" merge-base --is-ancestor "$full" HEAD \
  && [ $(( $(date +%s) - at )) -lt 86400 ]; then
  echo "gate: quick pass on this code, full pass on $full $(( ($(date +%s) - at) / 3600 )) h ago"
else
  echo "error: no gate passed on this code. Run apps/ios-native/scripts/quick-gate.sh (a full release-gate.sh pass in the last 24 h needed) or release-gate.sh." >&2; exit 1
fi

[ -f "$here/build-e2e.stamp" ] && [ "$(cat "$here/build-e2e.stamp")" = "$code" ] \
  || { echo "error: the app was not tried end to end on this code. Run apps/ios-native/scripts/e2e-gate.sh." >&2; exit 1; }
echo "gate: end to end pass on this code"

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

# The archive is unsigned, and the export signs with the entitlements it finds
# in it: without these the share sheet and the widgets reach no shared storage
# (every build up to 0.3.28). Extensions first, the app around them last; the
# app alone also takes the push environment, so Kore Cloud can wake it.
for bundle in "$app"/PlugIns/*.appex; do
  codesign -f -s - --entitlements apps/ios-native/scripts/app-group.entitlements "$bundle"
done
codesign -f -s - --entitlements apps/ios-native/scripts/app.entitlements "$app"

export_archive() {
  scripts/heavy xcodebuild -exportArchive -archivePath "$out/KoreNative.xcarchive" \
    -exportOptionsPlist "$1" -exportPath "$2" -allowProvisioningUpdates
}

# The same export kept here first: nothing is sent unless the app and both
# extensions, as signed for Apple, hold the App Group.
plutil -replace destination -string export -o "$out/export-check.plist" apps/ios-native/scripts/export-upload.plist
export_archive "$out/export-check.plist" "$out/check"
unzip -qo "$out"/check/*.ipa -d "$out/check"
for bundle in "Kore Native.app" "Kore Native.app/PlugIns/KoreShare.appex" "Kore Native.app/PlugIns/KoreWidgets.appex"; do
  signed="$(codesign -d --entitlements - --xml "$out/check/Payload/$bundle" 2>/dev/null)"
  printf '%s' "$signed" | grep -q '<string>group.app.kore.native.proto</string>' \
    || { echo "error: $bundle is signed without the App Group: not uploaded" >&2; exit 1; }
  # Its own keychain group, where the app keeps every key.
  printf '%s' "$signed" | plutil -extract application-identifier raw - 2>/dev/null | grep -q '^ZQG9377GFQ\.app\.kore\.native\.proto' \
    || { echo "error: $bundle is signed without its app identifier, so it has no keychain: not uploaded" >&2; exit 1; }
done
# Its own keychain group first (where every key is filed), then Kore (Tauri)
# for iPhone's, read when its data moves here (TauriKeychain.swift).
groups="$(codesign -d --entitlements - --xml "$out/check/Payload/Kore Native.app" 2>/dev/null \
  | plutil -extract keychain-access-groups xml1 -o - - 2>/dev/null | grep -o '<string>[^<]*</string>' | tr -d '\n' || true)"
[ "$groups" = '<string>ZQG9377GFQ.app.kore.native.proto</string><string>ZQG9377GFQ.app.kore.ios</string>' ] \
  || { echo "error: Kore Native.app is signed without its two keychain groups (its own, then Kore's): not uploaded" >&2; exit 1; }
# Kore (Tauri) for iPhone leaves its settings, chats and files in its own App
# Group (Move/TauriHandoff.swift): without it the app never finds them.
codesign -d --entitlements - --xml "$out/check/Payload/Kore Native.app" 2>/dev/null | grep -q '<string>group.app.kore</string>' \
  || { echo "error: Kore Native.app is signed without Kore's App Group, group.app.kore: not uploaded" >&2; exit 1; }
# Without it iOS gives the app no push token and only BGAppRefresh syncs it.
codesign -d --entitlements - --xml "$out/check/Payload/Kore Native.app" 2>/dev/null \
  | plutil -extract aps-environment raw - 2>/dev/null | grep -qx production \
  || { echo "error: Kore Native.app is signed without aps-environment production: not uploaded" >&2; exit 1; }
echo "signed with the App Group and their keychain: app, KoreShare, KoreWidgets; app with push"
rm -rf "$out/check"

export_archive apps/ios-native/scripts/export-upload.plist "$out/export"
printf '%s\n' "$notes" > "$out/what-to-test.txt"
echo "Uploaded Kore Native $version ($build). Commit apps/ios-native/project.yml."
echo "What to Test (App Store Connect, TestFlight, build $build, Test Details): $out/what-to-test.txt"
printf '%s\n' "$notes"
