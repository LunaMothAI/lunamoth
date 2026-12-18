#!/bin/sh
# One command: the character server, then the desktop pet.
#   scripts/lunamoth_up.sh            (OLV checkout at ../upstream/Open-LLM-VTuber or $LUNAMOTH_OLV_DIR)
# Stop: quit the pet from its menu bar moth, then kill the server (its pid is printed).
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
olv=${LUNAMOTH_OLV_DIR:-$here/../upstream/Open-LLM-VTuber}
port=${LUNAMOTH_PORT:-12393}

[ -x pet/build/LunaMothPet.app/Contents/MacOS/LunaMothPet ] || pet/build.sh >/dev/null

if curl -s --noproxy '*' -o /dev/null "http://127.0.0.1:$port/v1/status"; then
  echo "lunamoth already running on :$port"
else
  .venv/bin/lunamoth serve --olv-dir "$olv" --port "$port" &
  echo "lunamoth server pid $!"
  i=0
  until curl -s --noproxy '*' -o /dev/null "http://127.0.0.1:$port/v1/status"; do
    i=$((i + 1)); [ $i -gt 50 ] && { echo "server did not start"; exit 1; }; sleep 0.2
  done
fi
open pet/build/LunaMothPet.app --args "http://127.0.0.1:$port/pet/"  # open does not pass env vars
echo "pet open. Brain side: FREEFALL_CHARACTER_TAP=ws://127.0.0.1:$port/v1/tap LUNAMOTH_CARD=<card> freefall serve"
