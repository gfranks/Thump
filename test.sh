#!/bin/bash
# Checks readings against macOS's own tools. Pass a folder to also save screenshots of the interface there.
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/test
cp Tests/tests.swift build/test/main.swift
clang -c -O2 -Wall Sources/Hardware.c -o build/test/Hardware.o
sources=(Sources/{Readers,Preferences,Monitor,MenuBarItem,Details,SettingsView}.swift)
swiftc -swift-version 5 -import-objc-header Sources/Hardware.h "${sources[@]}" build/test/main.swift build/test/Hardware.o -o build/test/run
build/test/run "$@"
