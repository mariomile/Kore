#!/bin/bash
# [DEBUG-d4y5] Throwaway: the link double tap on four apps: just before and
# just after the hold-a-word commit, today's tip, and the tip with its fix.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$(git rev-parse --show-toplevel)
app=$(find "$PWD/build/Build/Products" -name "Kore Native.app" -maxdepth 3 | head -1)
kept="$RUNNER_TEMP/apps"; mkdir -p "$kept" shots
cp -R "$app" "$kept/tip.app"; cp -R "$app" "$kept/tipfixed.app"
variant() {
  local tree="$RUNNER_TEMP/$1"
  git -C "$root" fetch -q --depth=1 origin "$2" && git -C "$root" worktree add -f --detach "$tree" "$2" > /dev/null
  (cd "$tree/apps/ios-native" && cp "$root/apps/ios-native/ci/generate.sh" ci/ && ci/generate.sh > /dev/null
   xcodebuild build -project KoreNative.xcodeproj -scheme KoreNative -configuration Debug \
     -destination 'generic/platform=iOS Simulator' -derivedDataPath build ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
     CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= > build.log 2>&1 || { grep "error:" build.log | head; exit 1; })
  cp -R "$(find "$tree/apps/ios-native/build/Build/Products" -name "Kore Native.app" -maxdepth 3 | head -1)" "$kept/$1.app"
}
names="tip tipfixed"
variant after f259ede1fa97149a261983f893f278a356f2ae1f && names="after $names" || echo "TAPLOOP after did not build"
variant before 8e87fb518af268fa512c0976d4df765a00808dfe && names="before $names" || echo "TAPLOOP before did not build"
for name in $names; do
  rm -rf "$app"; cp -R "$kept/$name.app" "$app"
  xcrun simctl uninstall "$DEVICE" app.kore.native.proto || true
  xcrun simctl install "$DEVICE" "$app"
  TEST_RUNNER_KORE_VARIANT=$name TEST_RUNNER_KORE_VAULT="$PWD/ci-vault" TEST_RUNNER_KORE_SHOTS="$PWD/shots" \
    xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNative \
    -destination "id=$DEVICE" -derivedDataPath build -only-testing:KoreNativeUITests/LinkTapLoopTests 2>&1 \
    | tee "taploop-$name.log" | grep -E "TAP(LOOP|TRACE)|error:|Test Case .* (passed|failed)" || true
done
rm -rf "$app"; cp -R "$kept/tip.app" "$app"
