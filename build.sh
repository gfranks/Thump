#!/bin/bash
# Builds Thump.app and installs it to ~/Applications. Pass --build-only to skip installing.
set -euo pipefail
cd "$(dirname "$0")"
app=build/Thump.app
target=arm64-apple-macos14.0
rm -rf "$app" && mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
cp Icon/AppIcon.icns "$app/Contents/Resources/"
clang -c -O2 -Wall -target "$target" Sources/Hardware.c -o build/Hardware.o
swiftc -O -swift-version 5 -target "$target" -import-objc-header Sources/Hardware.h Sources/*.swift build/Hardware.o -o "$app/Contents/MacOS/Thump"
codesign --force --sign - "$app"
[[ "${1:-}" == --build-only ]] && exit 0
dest="$HOME/Applications/Thump.app"
mkdir -p "$HOME/Applications"
pkill -x Thump || true
rm -rf "$dest" && cp -R "$app" "$dest"
echo "Installed $dest"
