#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app=.build/Staggert.app
mkdir -p "$app/Contents/"{MacOS,Resources}
swiftc -swift-version 5 -O -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/Staggert"
cp Resources/Info.plist "$app/Contents/"
if test -f Resources/Staggert.icns; then cp Resources/Staggert.icns "$app/Contents/Resources/"; fi
codesign --force --entitlements Resources/Automation.entitlements --options runtime --timestamp=none --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
