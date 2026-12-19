#!/bin/sh
# Builds app/build/LunaMoth.app: Freefall's app with the LunaMoth character layer
# (Sources/FreefallApp/LunaMoth). Command Line Tools only; ad-hoc signature, so
# macOS asks for Screen Recording and Accessibility again after each rebuild.
#
#   scripts/lunamoth-app.sh [debug|release]
set -eu
cd "$(dirname "$0")/.."
config="${1:-release}"
scratch="${LUNAMOTH_BUILD_DIR:-build/swiftc}"
exe="$(scripts/swiftc-build.sh "$scratch" "$config" | tail -1)"
app="build/LunaMoth.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$exe" "$app/Contents/MacOS/LunaMoth"
cp Resources/LunaMoth-Info.plist "$app/Contents/Info.plist"
cp ../src/freefall/model_picks.json "$app/Contents/Resources/model_picks.json"
printf 'APPL????' > "$app/Contents/PkgInfo"

# Icon: OpenChara's moon moth (app/Resources/LunaMoth.png, 1024 px) -> .icns
iconset="build/LunaMoth.iconset"
rm -rf "$iconset" && mkdir -p "$iconset"
for s in 16 32 128 256 512; do
  sips -z $s $s Resources/LunaMoth.png --out "$iconset/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) Resources/LunaMoth.png --out "$iconset/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app/Contents/Resources/AppIcon.icns"
rm -rf "$iconset"

codesign --force --options runtime --entitlements Resources/Freefall.entitlements --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
