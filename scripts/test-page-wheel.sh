#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-page-wheel.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 Sources/PageWheelInput.swift Tests/PageWheelChecks.swift -o "$TEST_DIR/checks"
"$TEST_DIR/checks"
