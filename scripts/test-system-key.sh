#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-system-key-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -swift-version 5 "${sources[@]}" Tests/SystemLaunchKeyChecks.swift -o "$TEST_DIR/system-key-checks"
"$TEST_DIR/system-key-checks" "$TEST_DIR"
