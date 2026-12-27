#!/bin/bash
#
# The core sampler (src/cores/sampler): its loader and its sound, with the kernel's own
# soundfont and the example of the submodule TinySoundFont; our changes to TinySoundFont
# (src/cores/sampler/patches/tsf-*.diff) against it as it was. With the address and undefined behaviour
# sanitisers. Its description's names are its C++'s. What fonts.lua reads of a file.
#	RENDER=FILE.wav		only the factory voices, a phrase of each, to listen to; and
#				each one's peak and loudness
#	FONT=FILE.sf2		another font (with RENDER: its first presets, not the factory's)
#	DAMAGED=N		how many damaged files (300; 6000 when the loader changes)
# Needs g++, python3, a host LuaJIT and the submodule TinySoundFont.
#
# Usage: [RENDER=...] [FONT=...] [DAMAGED=N] tests/host/sampler/sampler-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
TSF=$REPO/src/cores/sampler/upstream
[ -f "$TSF/tsf.h" ] || skip "the submodule TinySoundFont is not checked out"
cd "$SRC" || exit 1
[ "$(sh cores/apply-patches.sh -w "$TSF" "$PWD"/cores/sampler/patches/tsf-{check,level,samples,voices,render,filter}.diff)" = yes ] ||
	{ echo "FAILED: cores/sampler/patches/tsf-*.diff do not apply"; exit 1; }
git -C "$TSF" show HEAD:tsf.h > "$OUT/tsf-upstream.h"
python3 cores/sampler/builtin.py "$OUT/builtin.sf2"
python3 cores/sampler/builtin.py "$OUT/again.sf2"
cmp "$OUT/builtin.sf2" "$OUT/again.sf2" || { echo "FAILED: builtin.py: not the same twice"; exit 1; }
need_cores sampler
INC="-I$HERE/inc -I$REPO/tests/host/tgqueue/inc -Icores/sampler -I$TSF -I$REPO/tools/render/hostinc -Iaudio -Icore -Isupport -I$OUT -I."
SAN="-fsanitize=undefined,address -fno-sanitize-recover=all"
[ -z "$RENDER" ] || SAN=
# (upstream's is not held to the sanitisers: it is what we compare with)
# shellcheck disable=SC2086
g++ -O2 -std=c++14 -w -c $INC -o "$OUT/upstream.o" "$HERE/upstream.cpp" &&
g++ -O2 -std=c++14 -Wall -Wno-comment $SAN $INC -DBUILTIN_FONT="\"$OUT/builtin.sf2\"" -o "$OUT/sampler-test" \
	"$HERE/sampler-test.cpp" cores/sampler/tonegenerator.cpp cores/sampler/font.cpp cores/sampler/builtin.S \
	support/arena.cpp "$OUT/upstream.o" || exit 1
NAMES=$("$OUT/sampler-test" names)
if [ -n "$RENDER" ]; then
	"$LUAJIT" - "$NAMES" "$FONT" <<'LUA' | "$OUT/sampler-test" play "${FONT:-none}" | {
	package.path = "lua/?.lua;cores/sampler/lua/?.lua;" .. package.path
	local spec, S = require "sampler", require "corespec"
	local voices = spec.banks[1].voices
	local _, by = S.params(S.complete(spec).voice)
	local places, count = {}, 0
	for name in arg[1]:gmatch "%S+" do places[name], count = count, count + 1 end
	if arg[2] ~= "" then
		voices = {}
		local fonts = require "fonts"
		for bank, list in pairs(assert(fonts.presets(arg[2]))) do
			for program, name in pairs(list) do voices[#voices + 1] = { name = name, font = { bank = bank, program = program } } end
		end
		table.sort(voices, function(a, b) return a.font.bank * 128 + a.font.program < b.font.bank * 128 + b.font.program end)
	end
	for i = 1, math.min(#voices, 24) do
		local voice, t = S.read_voice(spec, voices[i], {}), {}
		for name in arg[1]:gmatch "%S+" do
			t[#t + 1] = S.to_engine(by[name].row, voice.values[name], places)
		end
		print((voice.name:gsub(" ", "_")) .. " " .. table.concat(t, " "))
	end
LUA
	python3 -I -c 'import sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(sys.stdin.buffer.read()); w.close()' "$RENDER"; }
	exit
fi
EXAMPLE=${FONT:-$TSF/examples/florestan-subset.sf2}
export ASAN_OPTIONS=detect_leaks=0           # (upstream's, which nobody frees: ours are counted)
"$OUT/sampler-test" "$EXAMPLE" "${DAMAGED:-300}" || exit 1
python3 "$HERE/lastloop.py" "$OUT/bare.sf2"
python3 "$HERE/lastloop.py" "$OUT/padded.sf2" 46
"$OUT/sampler-test" loop "$OUT/padded.sf2" "$OUT/bare.sf2" || exit 1
# (a file cut short, that kept its size)
python3 -c 'import sys
with open(sys.argv[1], "wb") as f:
    f.write(b"RIFF" + (24 << 20).to_bytes(4, "little") + b"sfbkLIST\4\0\0\0INFO")
    f.truncate((24 << 20) + 8)' "$OUT/zeros.sf2"
# shellcheck disable=SC2086
"$LUAJIT" "$REPO/tools/corecheck.lua" . sampler $NAMES || { echo "FAILED: its names"; exit 1; }
"$LUAJIT" - "$OUT/builtin.sf2" "$EXAMPLE" "$OUT/zeros.sf2" <<'LUA' || { echo "FAILED: fonts.lua"; exit 1; }
package.path = "lua/?.lua;cores/sampler/lua/?.lua;" .. package.path
local fonts, spec = require "fonts", require "sampler"
local b = assert(fonts.presets(arg[1]))
for _, v in ipairs(spec.banks[1].voices) do             -- the factory voices' presets are there, by their names
	local f = v.font or {}
	assert(b[f.bank or 0] and b[f.bank or 0][f.program or 0], v.name)
end
assert(b[0][0] == "Soft Piano" and b[128][0] == "Drums")
fonts.files["pianos/grand_1.sf2"] = { [0] = { [0] = "Grand", [5] = "Upright" }, [8] = { [0] = "Soft" }, [128] = { [0] = "Kit" } }
table.insert(fonts.lists.fonts.names(), "pianos/grand_1.sf2")
local banks = fonts.banks()
assert(#banks == 3 and banks[1].name == "grand 1" and banks[2].name == "grand 1 8" and banks[3].name == "grand 1 Drums")
assert(banks[1].voices[6].name == "Upright" and banks[1].voices[6].font.program == 5 and not banks[1].voices[2])
local get = function(k) return ({ file = 1, bank = 8 })[k] end
assert(fonts.looks["font.program"].format(0, get) == "1 Soft" and fonts.looks["font.program"].format(4, get) == "5")
assert(next(assert(fonts.presets(arg[2]))) and not fonts.presets("Makefile"))
local began = os.clock()
assert(not fonts.presets(arg[3]) and os.clock() - began < 1, "a file whose end is zeros")
print("fonts.lua: ok")
LUA
