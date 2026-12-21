#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-shortcut-tests.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/Shortcut.swift Sources/HotKeyController.swift Tests/HotKeyChecks.swift -o "$TEST_DIR/shortcut-checks"
"$TEST_DIR/shortcut-checks"
