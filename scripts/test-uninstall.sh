#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-uninstall-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/Shortcut.swift Sources/Uninstall.swift Tests/UninstallChecks.swift -o "$TEST_DIR/uninstall-checks"
"$TEST_DIR/uninstall-checks" "$TEST_DIR" "$@"
