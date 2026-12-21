#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-sources.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 Sources/Shortcut.swift Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/SourceSelection.swift Tests/SourceSelectionChecks.swift -o "$TEST_DIR/checks"
"$TEST_DIR/checks"
