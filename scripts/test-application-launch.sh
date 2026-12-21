#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-launch-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -swift-version 5 "${sources[@]}" Tests/ApplicationLaunchChecks.swift -o "$TEST_DIR/launch-checks"
"$TEST_DIR/launch-checks" "$TEST_DIR"
