#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build/modules
flags=(-swift-version 6)
xcrun swiftc "${flags[@]}" -module-cache-path "$PWD/.build/modules" -target "$(uname -m)-apple-macos14.0" Core/*.swift App/Store.swift App/SnowAlerts.swift App/TrailAccess.swift Tests/Tests.swift Tests/ReleaseChecks.swift Tests/MapChecks.swift -o .build/test
.build/test "$@"
