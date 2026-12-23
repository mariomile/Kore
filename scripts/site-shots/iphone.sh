#!/bin/bash
# The website's iPhone pictures: the app built for the simulator, opened on
# the made-up vault, light and dark, into shots/. Needs DEVICE, a booted phone,
# and the UI tests built with SitePicturesTests.swift for the ones with taps.
#
#   iphone.sh <Kore Native.app> <vault folder> <file.xctestrun>
set -uo pipefail
app="$1"; vault="$2"; tests="$3"; bundle=app.kore.native.proto
mkdir -p shots
xcrun simctl install "$DEVICE" "$app"
export SIMCTL_CHILD_TZ="${TZ:-}"
shot() {
  local name="$1"; shift
  xcrun simctl terminate "$DEVICE" $bundle 2> /dev/null
  xcrun simctl launch "$DEVICE" $bundle -KoreVaultPath "$vault" -appearance.theme $mode -editor.spellCheck '<false/>' "$@"
  sleep 9
  xcrun simctl io "$DEVICE" screenshot "shots/iphone-$name-$mode.png"
}
# tap <test>…: tests of SitePicturesTests, which write their own pictures.
tap() {
  TEST_RUNNER_KORE_VAULT="$vault" TEST_RUNNER_KORE_SHOTS="$PWD/shots" TEST_RUNNER_KORE_SCHEME=$mode \
    xcodebuild test-without-building -xctestrun "$tests" -destination "id=$DEVICE" -parallel-testing-enabled NO \
    "${@/#/-only-testing:KoreNativeUITests/SitePicturesTests/}" 2>&1 | grep -E "error:|Test Case .*(passed|failed)" | cut -c1-3000
}
for mode in light dark; do
  xcrun simctl ui "$DEVICE" appearance $mode
  [ $mode = light ] && shot warmup -KoreStartURL korenative://today
  shot daily -KoreStartURL korenative://today
  shot notes -kore.allNotes.layout grid -KoreStartURL korenative://all
  shot note -KoreStartURL "korenative://open?path=Knowledge/Offline%20first.md"
  shot project -KoreStartURL "korenative://open?path=Projects/Project%20Atlas.md"
  shot search -KoreStartURL "korenative://search?q=offline"
  tap testCards testTypeViews testChat
done
# The pull that opens search, filmed; the launch before it is cut by hand.
xcrun simctl io "$DEVICE" recordVideo --codec=h264 --force "shots/iphone-pull-search-$mode.mp4" & film=$!
tap testPullToSearch
kill -INT $film; wait $film
rm -f shots/iphone-warmup-*
