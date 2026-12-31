#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
mkdir -p .build/modules
xcrun swiftc -swift-version 6 -module-cache-path "$PWD/.build/modules" Core/*.swift Tests/Live.swift -o .build/live
.build/live "$@"
