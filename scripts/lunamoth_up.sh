#!/bin/sh
# One command: build LunaMoth.app if needed and open it. LunaMoth is Freefall's
# app with the character layer: it starts Freefall's brain and the LunaMoth
# service (pet page, Live2D, speech synthesis) by itself. Settings: menu bar
# moth -> Settings… (Character, Live2D, Voice, Models, LunaMoth).
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
[ -x app/build/LunaMoth.app/Contents/MacOS/LunaMoth ] || app/scripts/lunamoth-app.sh release >/dev/null
open app/build/LunaMoth.app
echo "LunaMoth is running. Settings: menu bar moth -> Settings…   Logs: .lunamoth/logs/ and .lunamoth/freefall/logs/"
