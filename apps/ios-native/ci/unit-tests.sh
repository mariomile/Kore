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
  xcodebuild test-without-building -project KoreNative.xcodeproj -scheme KoreNativeUnit \
    -destination "id=$DEVICE" -derivedDataPath build "$@" > part.log 2>&1 || true
  cat part.log >> unit.log
  grep -E "error:|Test Case .* (failed|skipped)|Executed|\*\* TEST" part.log || true
  # A crash ends the bundle early: no closing line for it.
  grep -qE "Test Suite '(All|Selected) tests' (passed|failed)" part.log || { echo "::error::the tests did not run to the end"; exit 1; }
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
if grep EditorFuzzTests unit.log | grep -E "Exception|crash|Range \{" | head -5 | grep .; then
  echo "::error::the editor fuzz threw"; exit 1
fi
echo "Only known failures, if any."
