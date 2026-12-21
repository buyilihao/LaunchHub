#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -ne 1 || ! -f "$1" ]]; then
    echo 'Usage: bash scripts/benchmark-performance.sh /absolute/path/to/layout.json' >&2
    exit 1
fi
TEST_DIR=$(mktemp -d "${TMPDIR:-/tmp}/back2launchpad-performance-benchmark.XXXXXX")
trap 'rm -rf "$TEST_DIR"' EXIT
cp "$1" "$TEST_DIR/probe-layout.json"
# Benchmark the same packaged resources that the installed application loads.
cp -R dist/Back2Launch.app/Contents/Resources/Icons "$TEST_DIR/Icons"
sources=()
for source in Sources/*.swift; do
    if [[ "$source" != "Sources/main.swift" ]]; then sources+=("$source"); fi
done
swiftc -O -swift-version 5 "${sources[@]}" Tools/PerformanceProbe.swift -o "$TEST_DIR/performance-probe"
"$TEST_DIR/performance-probe" "$TEST_DIR"
