#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scripts/test.sh
scripts/build.sh Release
mkdir -p dist
ditto .build/Release/Snowbar.app dist/Snowbar.app
codesign --verify --deep --strict dist/Snowbar.app
ditto -c -k --keepParent --norsrc dist/Snowbar.app dist/Snowbar-macOS.zip
