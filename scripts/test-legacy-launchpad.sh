#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launch-legacy-launchpad-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 -module-cache-path "$TEST_DIR/ModuleCache" Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/Shortcut.swift Sources/LegacyLaunchpad.swift Sources/Application.swift Sources/LegacyLaunchpadResolver.swift Tests/LegacyLaunchpadChecks.swift -o "$TEST_DIR/legacy-launchpad-checks"
"$TEST_DIR/legacy-launchpad-checks" "$TEST_DIR"
