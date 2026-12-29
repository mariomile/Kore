#!/bin/bash
# See dmg-window-check.md. Usage: dmg-window-check.sh <kore checkout> <signed Kore dmg>
# Uses its own venv and temp folder, installs nothing, never opens the app.
# Whatever it switches (look, file extensions) it puts back, also on an error.
set -euo pipefail
repo="$(cd "$1" && pwd)"; source_dmg="$2"
out="$HOME/Desktop/dmg-window"; mkdir -p "$out"
work=$(mktemp -d)
[ ! -e /Volumes/Kore ] || { echo "a disk named Kore is already open: eject it first"; exit 1; }

dark() { osascript -e "tell application \"System Events\" to tell appearance preferences to $1"; }
was_dark=$(dark 'get dark mode')
was_extensions=$(defaults read NSGlobalDomain AppleShowAllExtensions 2>/dev/null || echo unset)
was_pathbar=$(defaults read com.apple.finder ShowPathbar 2>/dev/null || echo unset)
extensions_changed=no
yes_no() { case "$1" in 1|true|YES) echo true ;; *) echo false ;; esac; }
back() {
  set +e
  dark "set dark mode to $was_dark"
  hdiutil detach /Volumes/Kore -force > /dev/null 2>&1
  hdiutil detach "$work/source" -force > /dev/null 2>&1
  if [ "$was_pathbar" = unset ]; then defaults delete com.apple.finder ShowPathbar 2>/dev/null
  else defaults write com.apple.finder ShowPathbar -bool "$(yes_no "$was_pathbar")"; fi
  if [ "$extensions_changed" = yes ]; then
    if [ "$was_extensions" = unset ]; then defaults delete NSGlobalDomain AppleShowAllExtensions
    else defaults write NSGlobalDomain AppleShowAllExtensions -bool "$(yes_no "$was_extensions")"; fi
    killall Finder
  fi
  rm -rf "$work"
  echo "after: dark=$(dark 'get dark mode') extensions=$(defaults read NSGlobalDomain AppleShowAllExtensions 2>/dev/null || echo unset) pathbar=$(defaults read com.apple.finder ShowPathbar 2>/dev/null || echo unset)"
}
trap back EXIT
exec > >(tee "$out/log.txt") 2>&1   # not a pipe around a block: the trap must see extensions_changed

sw_vers
echo "before: dark=$was_dark extensions=$was_extensions pathbar=$was_pathbar"
# 1. The image, from the signed app of the released DMG.
mkdir "$work/source"
hdiutil attach "$source_dmg" -readonly -nobrowse -mountpoint "$work/source" > /dev/null
ditto "$work/source/Kore Native.app" "$work/Kore Native.app"
hdiutil detach "$work/source" > /dev/null
python3 -m venv "$work/venv"
"$work/venv/bin/pip" install -q --require-hashes --only-binary :all: -r "$repo/apps/macos-native/dmg/requirements.txt"
PYTHONDONTWRITEBYTECODE=1 "$work/venv/bin/python" "$repo/apps/macos-native/dmg/build.py" "$work/Kore Native.app" "$work/Kore-check.dmg"
echo "BUILD OK"; ls -l "$work/Kore-check.dmg" "$source_dmg"

# 2. The window, as someone who downloaded it sees it.
shot() { # name
  sleep 2
  osascript -e 'tell application "Finder" to activate'
  sleep 1
  local bounds; bounds=$(osascript -e 'tell application "Finder" to get bounds of front Finder window')
  echo "$1 bounds: $bounds"
  local left top right bottom; IFS=', ' read -r left top right bottom <<< "$bounds"
  screencapture -x -R "$((left - 20)),$((top - 20)),$((right - left + 40)),$((bottom - top + 40))" "$out/$1.png"
}
show() { hdiutil detach /Volumes/Kore > /dev/null 2>&1 || true; open "$work/Kore-check.dmg"; for _ in $(seq 20); do [ -d /Volumes/Kore ] && break; sleep 1; done; }
dark 'set dark mode to false'; show; shot 1-light
osascript -e 'tell application "Finder" to get displayed name of every item of disk "Kore"'
osascript -e 'tell application "Finder" to get position of every item of disk "Kore"'
osascript -e 'tell application "Finder" to set bounds of front Finder window to {100, 100, 1100, 800}'; shot 1b-light-wide
dark 'set dark mode to true'; show; shot 2-dark
osascript -e 'tell application "Finder" to set pathbar visible of front Finder window to true' || echo "PATH BAR NOT SET"
shot 3-dark-pathbar
osascript -e 'tell application "Finder" to set pathbar visible of front Finder window to false' || true
osascript -e 'tell application "Finder" to open computer container' || open /Volumes; shot 4-disk-icon
osascript -e 'tell application "Finder" to close front Finder window'
# 3. With every file extension shown, a setting many developers use.
extensions_changed=yes
defaults write NSGlobalDomain AppleShowAllExtensions -bool true; killall Finder; sleep 3
dark 'set dark mode to false'; show; shot 5-light-extensions
osascript -e 'tell application "Finder" to get displayed name of every item of disk "Kore"'
echo "ALL DONE"
