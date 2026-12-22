#!/bin/bash
# The website's Mac pictures: the released Kore Native, opened on the made-up
# vault at 2x, one window per picture, light and dark, into shots/.
#
#   mac.sh <Kore Native.app> <vault folder>
set -uo pipefail
app="$1"; vault="$2"; here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p shots tools
clang -fobjc-arc -framework Foundation -framework CoreGraphics "$here/display.m" -o tools/display
swiftc -O "$here/drive.swift" -o tools/drive
defaults write -g AppleShowScrollBars -string WhenScrolling
tools/display > display.log 2>&1 & screen=$!
sleep 6; cat display.log
tools/drive $$ trusted || { echo "::error::This Mac lets no script press keys"; exit 1; }

# start <mode>: the app on a fresh copy of the vault, in front, in place.
start() {
  mode=$1
  [ $mode = dark ] && defaults write -g AppleInterfaceStyle Dark || defaults delete -g AppleInterfaceStyle 2> /dev/null
  rm -rf "$PWD/vaults"; mkdir vaults; cp -Rp "$vault" vaults/
  "$app/Contents/MacOS/Kore Native" -KoreVaultPath "$PWD/vaults/$(basename "$vault")" -kore.mac.theme $mode -kore.mac.spellCheck NO \
    -KoreDemoEvents YES -KoreDemoChat YES -ApplePersistenceIgnoreState YES -AppleLanguages '(en)' -AppleLocale en_US > "app-$mode.log" 2>&1 & pid=$!
  sleep 8
  osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true"
  sleep 1; drive place; sleep 2
}
drive() { tools/drive $pid "$@"; }
shot() {
  drive park; sleep 1.5
  screencapture -x -o -l "$(drive window)" "shots/mac-$1-$mode.png"
  echo "mac-$1-$mode"
}
open_note() { drive key k cmd; sleep 1; drive type "$1"; sleep 1.5; drive key return; sleep 2.5; }

# The demo's meeting began a quarter of an hour ago: on a five minute mark it
# reads 10:45, not 10:43. Both daily notes fit in that minute.
sleep $(( 300 - $(date +%s) % 300 ))
start light; shot daily; kill $pid; sleep 1
start dark; shot daily; kill $pid; sleep 1

for each in light dark; do
  start $each
  open_note "Offline first"
  [ $mode = light ] && drive tree | sed -n '/page.scroll/,$p' | head -60
  drive click "Incoming backlinks"; sleep 1.5; shot note
  open_note "Project Atlas"; shot project
  drive click "sidebar.type.project"; sleep 2.5; shot table
  drive key d cmd; sleep 1.5; drive key k cmd; sleep 1; drive type "offline"; sleep 2; shot search
  kill $pid; sleep 2
done
kill $screen
