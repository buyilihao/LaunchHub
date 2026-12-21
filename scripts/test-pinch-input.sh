#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-pinch-input-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 Sources/Shortcut.swift Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/PinchRecognition.swift Sources/PinchInput.swift Sources/TrackpadEventSource.swift Tests/PinchInputChecks.swift -o "$TEST_DIR/pinch-input-checks"
"$TEST_DIR/pinch-input-checks"
