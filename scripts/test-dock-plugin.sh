#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-dock-plugin-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 -parse-as-library Tests/DockPluginChecks.swift -o "$TEST_DIR/plugin-checks"
"$TEST_DIR/plugin-checks" "$PWD/dist/Back2Launch.app/Contents/PlugIns/Back2LaunchpadDockTile.docktileplugin"
