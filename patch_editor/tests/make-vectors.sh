#!/bin/bash
#
# Writes the golden vectors (vectors/dx7.json, and vectors/cores/NAME.json for each
# synth described) from the Pi's own Lua, with tools/editor-vectors.lua and
# tools/editor-core-vectors.lua: run again when patch.lua, voices.lua or
# tx81z.lua changes what it gives, and commit the result. The banks are
# some of tests/gen-voice-tests.py's (junk in spare bits, bare data, wrong
# headers). Needs the host LuaJIT (tests/host/luajit.sh), Node and Python.
#
# Usage: make-vectors.sh [--check]
#   --check    writes nothing: exit status 1 if vectors/dx7.json is not
#              what the Pi's Lua gives now
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
. "$REPO/tests/host/luajit.sh"
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

# the engine's largest value of each voice byte
MAXES=$(cd "$HERE" && node --input-type=module -e "
import createEngine from '../site/engine.mjs';
const M = await createEngine();
console.log(Array.from({ length: 156 }, (_, i) => M._ed_voice_byte_max(i)).join());")

# the engine's TX81Z frequencies (md_tx81z_freq): "system coarse fine range
# frequency" a line, for tx81z.lua's dx7_of
(cd "$HERE" && node --input-type=module -e "
import createEngine from '../site/engine.mjs';
const M = await createEngine();
const p = M._malloc(16), lines = [];
for (const system of [1, 2]) for (let c = 0; c < 64; c++) for (let f = 0; f < 16; f++) for (let r = 0; r < 8; r++) {
	M.HEAPU8.fill(0, p, p + 16);
	M.HEAPU8[p + 4] = system; M.HEAPU8[p + 5] = c; M.HEAPU8[p + 6] = f; M.HEAPU8[p + 7] = r;
	lines.push(system + ' ' + c + ' ' + f + ' ' + r + ' ' + M._ed_tx81z_freq(p));
}
console.log(lines.join('\\n'));") > "$TMP/tx81z-freqs.txt"
export TX81Z_FREQS=$TMP/tx81z-freqs.txt

python3 "$REPO/tests/gen-voice-tests.py" "$TMP" >/dev/null
V=$TMP/test/sysex/voice
"$LUAJIT" "$REPO/tools/editor-vectors.lua" "$REPO" "$MAXES" \
	"$V/0001_Normal.syx" "$V/0022_dupraw.syx" "$V/24_bad checksum.syx" "$V/00216_spread216.syx" \
	"$V/17_rawlong.syx" "$V/13_badformat.syx" "$V/12_badcompany.syx" > "$TMP/dx7.json"
# each synth that the editor has by its description (tools/editor-core-vectors.lua)
CORES=$("$LUAJIT" "$REPO/tools/export-editor-schema.lua" "$REPO" cores)
mkdir -p "$TMP/cores" "$HERE/vectors/cores"
for c in $CORES; do "$LUAJIT" "$REPO/tools/editor-core-vectors.lua" "$REPO" "$c" > "$TMP/cores/$c.json"; done

if [ "$1" = --check ]; then
	for f in dx7.json $(cd "$TMP" && ls cores/*.json); do
		cmp -s "$TMP/$f" "$HERE/vectors/$f" || {
			echo "patch_editor/tests/vectors/$f is not current: run patch_editor/tests/make-vectors.sh"
			exit 1
		}
	done
	echo "golden vectors: current"
else
	rm -f "$HERE"/vectors/cores/*.json
	cp "$TMP/dx7.json" "$HERE/vectors/dx7.json"
	cp "$TMP"/cores/*.json "$HERE/vectors/cores/"
	echo "wrote $HERE/vectors/dx7.json, and vectors/cores/: $(echo $CORES)"
fi
