#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-icon-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
cp -R Resources/Icons "$TEST_DIR/IconMasters"
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -swift-version 5 "${sources[@]}" Tools/LauncherIconRenderer.swift Tests/IconChecks.swift -o "$TEST_DIR/icon-checks"
"$TEST_DIR/icon-checks" "$TEST_DIR" "$@"
