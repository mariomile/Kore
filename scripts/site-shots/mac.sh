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

for mode in light dark; do
  [ $mode = dark ] && defaults write -g AppleInterfaceStyle Dark || defaults delete -g AppleInterfaceStyle 2> /dev/null
  "$app/Contents/MacOS/Kore Native" -KoreVaultPath "$vault" -kore.mac.theme $mode -KoreDemoEvents YES -KoreDemoChat YES \
    -ApplePersistenceIgnoreState YES -AppleLanguages '(en)' -AppleLocale en_US > "app-$mode.log" 2>&1 & pid=$!
  sleep 8
  drive() { tools/drive $pid "$@"; }
  shot() {
    drive park; sleep 1.5
    screencapture -x -o -l "$(drive window)" "shots/mac-$1-$mode.png"
    sips -g pixelWidth -g pixelHeight "shots/mac-$1-$mode.png" | tail -2 | tr '\n' ' '; echo "mac-$1-$mode"
  }
  open_note() { drive key k cmd; sleep 1; drive type "$1"; sleep 1.5; drive key return; sleep 2; }
  osascript -e "tell application \"System Events\" to set frontmost of (first process whose unix id is $pid) to true"
  sleep 1; drive place; sleep 2
  [ $mode = light ] && drive tree | head -120
  drive key d cmd; sleep 2; shot daily
  open_note "Offline first"; drive click "Incoming backlinks"; sleep 1.5; shot note
  open_note "Project Atlas"; shot project
  drive click "Project"; sleep 2; shot table
  drive key d cmd; sleep 1.5; drive key k cmd; sleep 1; drive type "offline"; sleep 2; shot search
  kill $pid; sleep 2
done
kill $screen
