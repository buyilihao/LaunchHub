#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launch-backup-checks.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/Shortcut.swift Sources/LayoutBackup.swift Tests/BackupChecks.swift -o "$TEST_DIR/backup-checks"
"$TEST_DIR/backup-checks" "$TEST_DIR"
