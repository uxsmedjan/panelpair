#!/bin/sh
# Builds build/DisplayBar.app from the Swift package and signs it ad hoc.
set -eu
cd "$(dirname "$0")"

swift build -c release
binary="$(swift build -c release --show-bin-path)/DisplayBar"

app=build/DisplayBar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$binary" "$app/Contents/MacOS/DisplayBar"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
echo "$app"
