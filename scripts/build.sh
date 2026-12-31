#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode=${1:-Release}
flags=(-O)
if [[ $mode == Debug ]]; then flags=(-D DEBUG -Onone); elif [[ $mode != Release ]]; then exit 2; fi
app="$PWD/.build/$mode/Snowbar.app"
mkdir -p "$app/Contents/"{MacOS,Resources} .build/modules
cp Resources/Hunter.json Resources/Trails.{json,pack} "$app/Contents/Resources/"
cp Resources/Info.plist "$app/Contents/"
if [[ -f Resources/Snowbar.icns ]]; then cp Resources/Snowbar.icns "$app/Contents/Resources"; fi
xcrun swiftc -parse-as-library -module-name Snowbar -swift-version 6 -module-cache-path "$PWD/.build/modules" -target "$(uname -m)-apple-macos14.0" "${flags[@]}" Core/*.swift App/*.swift -o "$app/Contents/MacOS/Snowbar"
codesign -f -s - --entitlements Resources/Snowbar.entitlements "$app"
codesign --verify --strict "$app"
echo "$app"
