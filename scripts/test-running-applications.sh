#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-running-applications.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 -module-cache-path "$TEST_DIR/ModuleCache" Sources/RunningApplications.swift Tests/RunningApplicationChecks.swift -o "$TEST_DIR/checks"
"$TEST_DIR/checks"
