#!/bin/bash
# Runs KoreNativeTests on the app ci built (build/) and fails on any failure
# that ci/known-failures.txt does not name.
#
#   ci/unit-tests.sh all | ci/unit-tests.sh <Class or Class/testName>...
#
# The editor fuzz runs in a process of its own: its save check stops writing
# after ~920 sequences, and every suite after it would see empty files.
set -euo pipefail
cd "$(dirname "$0")/.."
: > unit.log

run() {
  local red=0
  # These pair with a server on this Mac over plain http, which only a Debug app takes.
  [ "${CONFIGURATION:-Debug}" = Debug ] || set -- "$@" -skip-testing:KoreNativeTests/PairingFlowTests -skip-testing:KoreNativeTests/AgentApprovalTests
  # A test that hangs fails after ten minutes, by name; the log names each
  # suite as it starts, so that a run stopped halfway says where it was.
  xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNativeUnit -configuration "${CONFIGURATION:-Debug}" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 600 \
    -destination "id=$DEVICE" -derivedDataPath build "$@" 2>&1 | tee part.log \
    | { grep --line-buffered -E "error:|Test Suite .* started|Test Case .* (failed|skipped)|Executed|\*\* TEST" || true; } || red=1
  cat part.log >> unit.log
  # A crash either ends the bundle early or restarts it past the crashed test,
  # which then has no "failed" line for the known list to judge.
  grep -qE "Test Suite '(All|Selected) tests' (passed|failed)" part.log && grep -qE "Executed [1-9]" part.log \
    || { echo "::error::the tests did not run to the end"; exit 1; }
  if grep "Restarting after unexpected exit" part.log; then echo "::error::the app crashed under a test"; exit 1; fi
  if [ $red = 1 ] && ! grep -qE "Test Case .* failed" part.log; then echo "::error::xcodebuild failed outside the tests"; exit 1; fi
}

if [ "$1" = all ]; then
  run -skip-testing:KoreNativeTests/EditorFuzzTests
  run -only-testing:KoreNativeTests/EditorFuzzTests
else
  suites=() fuzz=()
  for name in "$@"; do
    case "$name" in
      EditorFuzzTests*) fuzz+=("-only-testing:KoreNativeTests/$name") ;;
      *) suites+=("-only-testing:KoreNativeTests/$name") ;;
    esac
  done
  [ ${#suites[@]} -eq 0 ] || run "${suites[@]}"
  [ ${#fuzz[@]} -eq 0 ] || run "${fuzz[@]}"
fi

grep -vE '^(#|$)' ci/known-failures.txt > known.txt
new=$(sed -nE "s/.*Test Case '-\[KoreNativeTests\.([A-Za-z0-9_]+ [A-Za-z0-9_]+)\]' failed.*/\1/p" unit.log | sort -u | grep -vEf known.txt || true)
if [ -n "$new" ]; then echo "::error::new failures:"; echo "$new"; exit 1; fi
# The fuzz is known to fail its save check; a thrown exception is not.
if grep EditorFuzzTests unit.log | grep -E "Exception|crash|Range \{"; then
  echo "::error::the editor fuzz threw"; exit 1
fi
echo "Only known failures, if any."
