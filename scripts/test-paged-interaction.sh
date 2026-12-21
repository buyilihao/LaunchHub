#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-paged-interaction.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -swift-version 5 -module-cache-path "$TEST_DIR/ModuleCache" "${sources[@]}" Tests/PagedInteractionChecks.swift Tests/PagedInteraction/*.swift -o "$TEST_DIR/paged-interaction-checks"
"$TEST_DIR/paged-interaction-checks" "$TEST_DIR" "$@"
