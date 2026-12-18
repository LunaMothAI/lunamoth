#!/bin/sh
# Builds pet/build/LunaMothPet.app with the Command Line Tools (no Xcode).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/build/LunaMothPet.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/Info.plist"
swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework WebKit \
  -o "$app/Contents/MacOS/LunaMothPet" "$here/LunaMothPet.swift"
codesign --force --sign - "$app" >/dev/null 2>&1 || echo "note: ad-hoc signing failed; the app still runs locally"
echo "$app"
