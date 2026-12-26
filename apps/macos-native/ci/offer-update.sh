#!/bin/bash
# Offers a held build ("[dmg] [hold]") to every installed app: its release's
# own appcast.xml, the very file its run signed, replaces the one in the feed.
# Its DMG must still be the one that was checked by hand.
# Usage: offer-update.sh <owner/repo> <release tag> <sha256 of the DMG>
set -euo pipefail
repo=$1 tag=$2 checked=$3
release=$(gh api "repos/$repo/releases/tags/$tag" --jq .id)
held=$(gh api "repos/$repo/releases/$release/assets" --jq '.[] | select(.name=="appcast.xml") | .id')
[[ "$held" =~ ^[0-9]+$ ]] || { echo "error: $tag holds no appcast.xml" >&2; exit 1; }
dmg=$(gh api "repos/$repo/releases/$release/assets" --jq '.[] | select(.name | endswith(".dmg")) | .id')
[[ "$dmg" =~ ^[0-9]+$ ]] || { echo "error: $tag holds no single DMG" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
file=$work/appcast.xml
gh api -H "Accept: application/octet-stream" "repos/$repo/releases/assets/$dmg" > "$work/app.dmg"
[ "$(sha256sum < "$work/app.dmg" | cut -d' ' -f1)" = "$checked" ] || { echo "error: $tag's DMG is not the one that was checked" >&2; exit 1; }
gh api -H "Accept: application/octet-stream" "repos/$repo/releases/assets/$held" > "$file"
grep -q "/$tag/" "$file" && grep -q "sparkle:edSignature" "$file" || { echo "error: not $tag's signed feed" >&2; exit 1; }
feed=$(gh api "repos/$repo/releases/tags/native-mac-updates" --jq .id)
for old in $(gh api "repos/$repo/releases/$feed/assets" --jq '.[] | select(.name=="appcast.xml") | .id'); do
  gh api -X DELETE "repos/$repo/releases/assets/$old"
done
gh api -X POST -H "Content-Type: application/xml" --input "$file" \
  "https://uploads.github.com/repos/$repo/releases/$feed/assets?name=appcast.xml" --jq .browser_download_url
