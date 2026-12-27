# Sourced by release-gate.sh and quick-gate.sh, which set `here`, `heavy`,
# `udid` and `work` and stand in `here`: the flows both run on the real app.

# The editor's own flows: selecting words and blocks, the caret, holds, swipes
# and drags. They judge what a gesture does, so one look is enough.
editor_flows="-only-testing:KoreNativeUITests/SelectionTests -only-testing:KoreNativeUITests/GesturesTests \
  -only-testing:KoreNativeUITests/BlockTests -only-testing:KoreNativeUITests/EditorGestureATests"

# Flows that each hold a fault someone once met in the app, by the vault they
# are written for.
fault_flows="-only-testing:KoreNativeUITests/DailyHeaderTests -only-testing:KoreNativeUITests/CaretTests \
  -only-testing:KoreNativeUITests/ChatKeyboardUITests/testTypingKeepsThePageInPlaceAndTheKeyboardGoes \
  -only-testing:KoreNativeUITests/ChatTests/testTheKeyboardLeavesTheHeaderAndTheComposerInSight \
  -only-testing:KoreNativeUITests/KeylineTests -only-testing:KoreNativeUITests/KeyboardCornersTests \
  -only-testing:KoreNativeUITests/FormatTests/testSuggestionsFloatAboveTheKeyboard \
  -only-testing:KoreNativeUITests/TaskEmbedFlowTests"
long_note_flows="-only-testing:KoreNativeUITests/EditorParityTests -only-testing:KoreNativeUITests/EditorScrollTests"
full_day_flows="-only-testing:KoreNativeUITests/DailyParityTests"

# How many tests the flows hold, from their sources: a class or Class/testName.
flow_count() {
  total=0
  for flow in "$@"; do
    flow="${flow#-only-testing:KoreNativeUITests/}"
    case "$flow" in
      */*) total=$((total + 1)) ;;
      *) total=$((total + $(grep -cE '^ +func test[A-Za-z0-9_]*\(' "$here/KoreNativeUITests/$flow.swift"))) ;;
    esac
  done
  echo "$total"
}

# run_flows <name> <light|dark> <vault maker> <-only-testing:...>...: the flows
# on the Release app, the one that goes to TestFlight, over a fresh vault. Red
# when one fails, is skipped or did not run. The log is $work/<name>-<look>.log.
run_flows() {
  name="$1" look="$2" maker="$3"; shift 3
  log="$work/$name-$look.log" count="$(flow_count "$@")"
  echo "gate: $name ($look, $count tests)"
  # A fresh app too: a demo or a test run can leave a made-up Kore Cloud
  # connection in the simulator's keychain, and Settings then shows other pages.
  whole_keyboard
  xcrun simctl uninstall "$udid" app.kore.native.proto
  xcrun simctl keychain "$udid" reset
  rm -rf "$work/vault"
  python3 "$here/$maker" "$work/vault" > /dev/null
  TEST_RUNNER_KORE_VAULT="$work/vault" TEST_RUNNER_KORE_SHOTS="$work/shots" TEST_RUNNER_KORE_SCHEME="$look" \
    "$heavy" xcodebuild test -project KoreNative.xcodeproj -scheme KoreNative -destination "id=$udid" \
    -derivedDataPath build-ui -configuration Release "$@" > "$log" 2>&1 \
    || { grep -E "error|XCTAssert|failed" "$log" | tail -30; echo "gate: $name $look FAILED ($log)" >&2; exit 1; }
  grep -q "Executed $count tests, with 0 failures" "$log" \
    || { grep -E "skipped|Executed" "$log" | tail -10; echo "gate: $name $look did not run its $count tests" >&2; exit 1; }
}

# whole_keyboard: a hardware key pressed by a flow (typeKey) is remembered by
# the simulator, across restarts too: from then on it shows only the bar over
# the keyboard, and whatever makes room for the keyboard is never tried.
whole_keyboard() {
  xcrun simctl boot "$udid" 2>/dev/null || true
  xcrun simctl bootstatus "$udid" -b > /dev/null
  for key in HardwareKeyboardLastSeen AutomaticMinimizationEnabled; do
    xcrun simctl spawn "$udid" defaults write com.apple.keyboard.preferences "$key" -bool NO
  done
  xcrun simctl shutdown "$udid"
  xcrun simctl boot "$udid"
  xcrun simctl bootstatus "$udid" -b > /dev/null
}

# fresh_light: the unit tests read pixels of light pages, and a dark run left
# on the simulator (its look, the app's own) turned three of them red.
fresh_light() {
  whole_keyboard
  xcrun simctl uninstall "$udid" app.kore.native.proto
  xcrun simctl ui "$udid" appearance light
}
