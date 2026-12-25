#!/bin/sh
# Usage: Tests/run.sh [screenshot.png]
set -e
cd "$(dirname "$0")/.."
BIN="$(mktemp -d)/bbtest"
swiftc -swift-version 5 App/SnapshotStore.swift App/BlockbenchHost.swift Tests/main.swift -o "$BIN"
"$BIN" App "$@"
