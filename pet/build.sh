#!/bin/sh
# Builds pet/build/LunaMothPet.app with the Command Line Tools (no Xcode).
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/build/LunaMothPet.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$here/Info.plist" "$app/Contents/Info.plist"

# App icon: OpenChara's moon moth (pet/Assets/AppIcon.png, 1024px) -> .icns
iconset="$here/build/AppIcon.iconset"
rm -rf "$iconset" && mkdir -p "$iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s "$here/Assets/AppIcon.png" --out "$iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$here/Assets/AppIcon.png" --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$iconset"

swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macos14.0" \
  -framework AppKit -framework WebKit -framework SwiftUI -framework ServiceManagement \
  -o "$app/Contents/MacOS/LunaMothPet" "$here"/Sources/*.swift
codesign --force --sign - "$app" >/dev/null 2>&1 || echo "note: ad-hoc signing failed; the app still runs locally"
echo "$app"
