#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-performance-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -O -swift-version 5 -module-cache-path "$TEST_DIR/ModuleCache" "${sources[@]}" Tests/PerformanceChecks.swift -o "$TEST_DIR/performance-checks"
"$TEST_DIR/performance-checks" "$TEST_DIR"
