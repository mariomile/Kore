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
# The clips film the screen, where the Dock would cover the foot of the window.
defaults write com.apple.dock autohide -bool true; killall Dock
tools/display > display.log 2>&1 & screen=$!
sleep 6; cat display.log
tools/drive $$ trusted || { echo "::error::This Mac lets no script press keys"; exit 1; }

# start <mode>: the app on a fresh copy of the vault, in front, in place.
start() {
  mode=$1
  [ $mode = dark ] && defaults write -g AppleInterfaceStyle Dark || defaults delete -g AppleInterfaceStyle 2> /dev/null
  defaults delete app.kore.native.mac 2> /dev/null
  rm -rf "$PWD/vaults"; mkdir vaults; cp -Rp "$vault" vaults/
  "$app/Contents/MacOS/Kore Native" -KoreVaultPath "$PWD/vaults/$(basename "$vault")" -kore.mac.theme $mode -kore.mac.spellCheck NO \
    -KoreDemoEvents YES -KoreDemoChat YES -chat.name Sam -ApplePersistenceIgnoreState YES -AppleLanguages '(en)' -AppleLocale en_US > "app-$mode.log" 2>&1 & pid=$!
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
# film <name> <seconds>: the window as a clip, in the background, with the pointer.
film() { screencapture -x -v -C -V "$2" -R80,50,1280,791 "shots/mac-$1-$mode.mov" & camera=$!; sleep 1.5; }
# The palette's field: a click, because after a click on the page ⌘K leaves
# the keys where they were.
palette() { drive key k cmd; sleep 1; drive at 400 198; sleep 0.5; drive type "$1"; sleep 2; }
open_note() { palette "$1"; drive key return; sleep 2.5; }

# The demo's meeting began a quarter of an hour ago: on a five minute mark it
# reads 10:45, not 10:43. Both daily notes fit in that minute.
sleep $(( 300 - $(date +%s) % 300 ))
start light; shot daily; kill $pid; sleep 1
start dark; shot daily; kill $pid; sleep 1

for each in light dark; do
  start $each
  open_note "Project Atlas"; shot project
  [ $mode = light ] && drive tree | head -90
  drive click "sidebar.type.project"; sleep 2.5; shot table
  for view in board calendar timeline; do drive click "type.view.$view"; sleep 2.5; shot $view; done
  drive key d cmd; sleep 1.5; palette "offline"; shot search
  drive key escape; sleep 1
  # Beside the day, whose tasks are the ones the demo reply names.
  drive key d cmd; sleep 1.5; drive key '\' opt+cmd; sleep 1.5; drive key j cmd; sleep 2
  drive click "chat.composer"; sleep 0.5; drive type "What should I do today?"
  [ $mode = dark ] && film chat-stream 13
  drive key return; [ $mode = dark ] && wait $camera || sleep 10
  shot chat
  kill $pid; sleep 2
  start $each
  open_note "Offline first"; drive click "Incoming backlinks"; sleep 1.5; shot note
  kill $pid; sleep 2
done
# Last, because it changes the vault: a card taken to the next lane.
start dark
drive click "sidebar.type.project"; sleep 2; drive click "type.view.board"; sleep 1; drive park; sleep 2
film board-drag 8; drive drag "Winter guide" "Done"; wait $camera; shot dragged
kill $pid; kill $screen
