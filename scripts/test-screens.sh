#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-screen-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/Shortcut.swift Sources/ScreenPlacement.swift Tests/ScreenChecks.swift -o "$TEST_DIR/screen-checks"
"$TEST_DIR/screen-checks" "$@"
