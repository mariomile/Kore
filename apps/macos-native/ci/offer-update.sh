#!/bin/bash
# Offers a held build ("[dmg] [hold]") to every installed app: its release's
# own appcast.xml, the very file its run signed, replaces the one in the feed.
# Usage: offer-update.sh <owner/repo> <release tag>
set -euo pipefail
repo=$1 tag=$2
release=$(gh api "repos/$repo/releases/tags/$tag" --jq .id)
held=$(gh api "repos/$repo/releases/$release/assets" --jq '.[] | select(.name=="appcast.xml") | .id')
[[ "$held" =~ ^[0-9]+$ ]] || { echo "error: $tag holds no appcast.xml" >&2; exit 1; }
file=$(mktemp)
trap 'rm -f "$file"' EXIT
gh api -H "Accept: application/octet-stream" "repos/$repo/releases/assets/$held" > "$file"
grep -q "/$tag/" "$file" && grep -q "sparkle:edSignature" "$file" || { echo "error: not $tag's signed feed" >&2; exit 1; }
feed=$(gh api "repos/$repo/releases/tags/native-mac-updates" --jq .id)
for old in $(gh api "repos/$repo/releases/$feed/assets" --jq '.[] | select(.name=="appcast.xml") | .id'); do
  gh api -X DELETE "repos/$repo/releases/assets/$old"
done
gh api -X POST -H "Content-Type: application/xml" --input "$file" \
  "https://uploads.github.com/repos/$repo/releases/$feed/assets?name=appcast.xml" --jq .browser_download_url
