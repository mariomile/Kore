#!/bin/bash
# Runs KoreNativeTests on the app ci built (build/) and fails on any failure
# that ci/known-failures.txt does not name.
#
#   ci/unit-tests.sh all | ci/unit-tests.sh <Class or Class/testName>...
#
# The editor fuzz runs in processes of its own, one for each half: the
# simulator's pasteboard keeps a file open for each text cut or pasted, and a
# process that runs out of them saves empty files.
set -euo pipefail
cd "$(dirname "$0")/.."
: > unit.log

run() {
  local red=0
  # These pair with a server on this Mac over plain http, which only a Debug app takes.
  [ "${CONFIGURATION:-Debug}" = Debug ] || set -- "$@" -skip-testing:KoreNativeTests/PairingFlowTests -skip-testing:KoreNativeTests/AgentApprovalTests
  TEST_RUNNER_KoreShotsDir="$PWD/shots" xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNativeUnit -configuration "${CONFIGURATION:-Debug}" \
    -destination "id=$DEVICE" -derivedDataPath build "$@" > part.log 2>&1 || red=1
  cat part.log >> unit.log
  grep -E "error:|Test Case .* (failed|skipped)|Executed|\*\* TEST" part.log || true
  # A crash either ends the bundle early or restarts it past the crashed test,
  # which then has no "failed" line for the known list to judge.
  grep -qE "Test Suite '(All|Selected) tests' (passed|failed)" part.log && grep -qE "Executed [1-9]" part.log \
    || { echo "::error::the tests did not run to the end"; exit 1; }
  if grep "Restarting after unexpected exit" part.log; then echo "::error::the app crashed under a test"; exit 1; fi
  if [ $red = 1 ] && ! grep -qE "Test Case .* failed" part.log; then echo "::error::xcodebuild failed outside the tests"; exit 1; fi
}

fuzz_halves=(EditorFuzzTests/testRandomEditSequences EditorFuzzTests/testRandomEditSequencesSecondHalf)
fuzz=()
if [ "$1" = all ]; then
  run -skip-testing:KoreNativeTests/EditorFuzzTests
  fuzz=("${fuzz_halves[@]}")
else
  suites=()
  for name in "$@"; do
    case "$name" in
      EditorFuzzTests) fuzz+=("${fuzz_halves[@]}") ;;
      EditorFuzzTests/*) fuzz+=("$name") ;;
      *) suites+=("-only-testing:KoreNativeTests/$name") ;;
    esac
  done
  [ ${#suites[@]} -eq 0 ] || run "${suites[@]}"
fi
for name in ${fuzz[@]+"${fuzz[@]}"}; do run "-only-testing:KoreNativeTests/$name"; done

grep -vE '^(#|$)' ci/known-failures.txt > known.txt
new=$(sed -nE "s/.*Test Case '-\[KoreNativeTests\.([A-Za-z0-9_]+ [A-Za-z0-9_]+)\]' failed.*/\1/p" unit.log | sort -u | grep -vEf known.txt || true)
if [ -n "$new" ]; then echo "::error::new failures:"; echo "$new"; exit 1; fi
echo "Only known failures, if any."
