#!/bin/bash
# The speed log's logic tests (KoreNativeTests/SpeedRecorderTests) on Linux:
# the files with no Apple framework, built as a package. A minute, no Mac.
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/Sources/Kore_Native" "$work/Tests/T"
cp KoreNative/Speed/Speed{Action,Log,Recorder}.swift "$work/Sources/Kore_Native/"
cp KoreNativeTests/SpeedRecorderTests.swift "$work/Tests/T/"
cat > "$work/Package.swift" <<'P'
// swift-tools-version:5.9
import PackageDescription
let package = Package(name: "Speed", targets: [.target(name: "Kore_Native"), .testTarget(name: "T", dependencies: ["Kore_Native"])])
P
cd "$work" && swift test
