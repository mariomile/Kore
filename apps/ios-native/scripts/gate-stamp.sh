#!/bin/sh
# The code the release gate checked: the commit and every uncommitted change
# under apps/ios-native, except the version lines testflight.sh writes and
# the gate's own stamp. Same output, same code.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
cd "$here"
{
  git rev-parse HEAD
  git diff HEAD -- . ':(exclude)project.yml' ':(exclude)build-gate.stamp' ':(exclude)KoreNative.xcodeproj'
  git diff HEAD -- project.yml | grep -Ev "^[-+]    (MARKETING_VERSION|CURRENT_PROJECT_VERSION):" | grep -E "^[-+] " || true
  git ls-files --others --exclude-standard -- . ':(exclude)build-gate.stamp' ':(exclude)build*/**' | while read -r f; do shasum "$f"; done
} | shasum | cut -d' ' -f1
