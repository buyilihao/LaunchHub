#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-source-watch.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -O -swift-version 5 -module-cache-path "$TEST_DIR/modules" "${sources[@]}" Tests/ApplicationSourceChecks.swift Tests/ApplicationSources/*.swift -o "$TEST_DIR/checks"
"$TEST_DIR/checks" "$TEST_DIR"
