#!/bin/sh
# Builds the app's three modules with swiftc directly, for machines whose
# Command Line Tools cannot link a SwiftPM manifest (a PackageDescription
# that does not match its swiftinterface). Same sources and settings as
# Package.swift: FreefallCore -> FreefallClient -> FreefallApp.
#
#   scripts/swiftc-build.sh OUT_DIR [debug|release]
# Prints the path of the FreefallApp executable.
set -eu
cd "$(dirname "$0")/.."
out="${1:?usage: swiftc-build.sh OUT_DIR [debug|release]}"
config="${2:-debug}"
mkdir -p "$out"
target="$(uname -m)-apple-macos14.0"
opt="-Onone -g"
[ "$config" = release ] && opt="-O"
common="-swift-version 5 -target $target $opt -I $out -L $out"

module() {
  name="$1"; shift
  # shellcheck disable=SC2046,SC2086
  swiftc $common -parse-as-library -module-name "$name" -emit-module -emit-module-path "$out/$name.swiftmodule" \
    -emit-library -static -o "$out/lib$name.a" "$@" $(find Sources/"$name" -name '*.swift')
}

module FreefallCore
module FreefallClient
# shellcheck disable=SC2086
swiftc $common -module-name FreefallApp -lFreefallCore -lFreefallClient \
  -framework ScreenCaptureKit -framework AVFoundation -framework Speech -framework ApplicationServices \
  -framework AppKit -framework Carbon -framework CoreAudio -framework AudioToolbox -framework ServiceManagement \
  -framework Security -framework WebKit -framework SwiftUI \
  -o "$out/FreefallApp" $(find Sources/FreefallApp -name '*.swift')
echo "$out/FreefallApp"
