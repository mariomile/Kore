#!/bin/bash
# Picks the runner's newest Xcode and generates KoreMac.xcodeproj. The app
# targets macOS 27; on a runner whose newest SDK is older it targets that SDK.
set -euo pipefail
cd "$(dirname "$0")/.."
sudo xcode-select -s "$(ls -d /Applications/Xcode*.app | sort -V | tail -1)"
xcodebuild -version
sw_vers
sdk=$(xcrun --sdk macosx --show-sdk-version)
if [ "${sdk%%.*}" -lt 27 ]; then
  echo "::warning::macOS $sdk SDK: building for ${sdk%%.*}.0, not the 27.0 the app ships for"
  sed -i '' "s/macOS: '27.0'/macOS: '${sdk%%.*}.0'/" project.yml
fi
command -v xcodegen > /dev/null || HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
xcodegen
