#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-focus-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 Sources/LauncherFocus.swift Tests/LauncherFocusChecks.swift -o "$TEST_DIR/focus-checks"
"$TEST_DIR/focus-checks"
