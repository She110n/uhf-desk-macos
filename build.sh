#!/bin/bash
set -eu
cd "$(dirname "$0")"
app="${APP_PATH:-/Applications/UHFDesk.app}"
swiftc Core.swift Reader.swift Tests.swift -o tests
./tests
swiftc Core.swift Reader.swift Memory.swift MemoryTests.swift -o checks && ./checks
swiftc Core.swift Reader.swift Discovery.swift DiscoveryTest.swift -o detect
./detect
swiftc Core.swift Reader.swift Memory.swift Discovery.swift WriteReceipt.swift Integration.swift -o exercise
python3 simulate.py
if [[ "${1:-}" == "--test" ]]; then exit 0; fi
swiftc -O Core.swift Reader.swift Memory.swift Discovery.swift Identity.swift WriteReceipt.swift Desk.swift Views.swift -o UHFDesk
mkdir -p "$app/Contents/MacOS"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Resources"
cp WaveTag.icns "$app/Contents/Resources/"
cp UHFDesk "$app/Contents/MacOS/UHFDesk.new"
mv "$app/Contents/MacOS/UHFDesk.new" "$app/Contents/MacOS/UHFDesk"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
plutil -lint "$app/Contents/Info.plist"