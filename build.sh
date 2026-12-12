#!/bin/zsh
set -eu
cd "${0:A:h}"
app="${1:-$PWD/build/AI Usage Monitor.app}"
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" -parse-as-library -O Sources/*.swift -o "$app/Contents/MacOS/AIUsageMonitor"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
