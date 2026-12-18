#!/bin/sh
# One command: build the desktop pet if needed and open it. The pet starts the
# character service (and, with an OpenRouter key, Freefall's brain) by itself;
# the card, keys, voice and prompt are set in its Settings window (menu bar moth
# -> 设置…, or right-click her).
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
[ -x pet/build/LunaMothPet.app/Contents/MacOS/LunaMothPet ] || pet/build.sh >/dev/null
open pet/build/LunaMothPet.app
echo "LunaMoth is on your desktop. Settings: menu bar moth -> 设置…   Logs: .lunamoth/logs/"
