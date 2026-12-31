#!/bin/bash
# The isolated AppKit target used by the opt-in live checks. Never packaged with the client.
set -euo pipefail
cd "$(dirname "$0")/../../.."
work="$PWD/.build/mac"
mkdir -p "$work"
qa=$(mktemp -d "$work/form.XXXXXX")
app="$qa/DraftForm.app"
mkdir -p "$app/Contents/MacOS"
swiftc -parse-as-library -target "$(uname -m)-apple-macosx14.0" \
    macos/LeapAshore/Tools/SkydiveForm.swift -o "$app/Contents/MacOS/DraftForm"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DraftForm</string>
<key>CFBundleIdentifier</key><string>site.mortyyjt.leapashore.syntheticdraft</string>
<key>CFBundleName</key><string>DraftForm</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
</dict></plist>
PLIST
codesign --sign - "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
