#!/bin/bash
#
# Writes the golden vectors (vectors/dx7.json) from the Pi's own Lua, with
# tools/editor-vectors.lua: run again when patch.lua, voices.lua or
# tx81z.lua changes what it gives, and commit the result. The banks are
# some of tests/gen-voice-tests.py's (junk in spare bits, bare data, wrong
# headers). Needs the host LuaJIT (LUAJIT, default
# ~/build/luajit-host/src/luajit), Node and Python.
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# the engine's largest value of each voice byte
MAXES=$(cd "$HERE" && node --input-type=module -e "
import createEngine from '../site/engine.mjs';
const M = await createEngine();
console.log(Array.from({ length: 156 }, (_, i) => M._ed_voice_byte_max(i)).join());")

python3 "$REPO/tests/gen-voice-tests.py" "$TMP" >/dev/null
V=$TMP/test/sysex/voice
"$LUAJIT" "$REPO/tools/editor-vectors.lua" "$REPO" "$MAXES" \
	"$V/0001_Normal.syx" "$V/0022_dupraw.syx" "$V/24_bad checksum.syx" "$V/00216_spread216.syx" \
	"$V/17_rawlong.syx" "$V/13_badformat.syx" "$V/12_badcompany.syx" > "$HERE/vectors/dx7.json"
echo "wrote $HERE/vectors/dx7.json"
