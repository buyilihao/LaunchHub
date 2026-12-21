#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launch-layout-repository.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
swiftc -swift-version 5 -module-cache-path "$TEST_DIR/ModuleCache" Sources/IconStyle.swift Sources/Layout.swift Sources/PageLayout.swift Sources/Shortcut.swift Sources/LayoutRepository.swift Tests/LayoutRepositoryChecks.swift -o "$TEST_DIR/repository-checks"
"$TEST_DIR/repository-checks" "$TEST_DIR"
