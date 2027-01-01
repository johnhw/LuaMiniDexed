#!/bin/bash
#
# The core pad (src/cores/pad): the waves that it makes (their harmonics, a file's pitch, damaged files,
# memory), the notes that play them, and the loops that make these (loops-test.cpp), with the address and undefined behaviour sanitisers. Its
# description's names are its C++'s.
#	RENDER=FILE.wav		only the factory voices, a phrase of each, to listen to; and
#				each one's peak and loudness
#	TONE="cutoff=50 ..."	with RENDER: the TG's settings (../cores/tonesettings.h)
#	FIND="FILE.wav ..."	only the pitch that is found in these files
#	DAMAGED=N		how many damaged files (200)
# Needs g++ and a host LuaJIT.
#
# Usage: [RENDER=...] [FIND=...] [DAMAGED=N] tests/host/pad/pad-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores pad
SAN="-fsanitize=undefined,address -fno-sanitize-recover=all"
[ -z "$RENDER$FIND" ] || SAN=
# shellcheck disable=SC2086
g++ -O2 -std=c++14 -Wall -Wno-psabi -Wno-comment $SAN -I"$REPO/tests/host/sampler/inc" -Icores/pad "${TGNotes[@]}" -include "$HERE/nomemory.h" -o "$OUT/pad-test" \
	"$HERE/pad-test.cpp" cores/pad/tonegenerator.cpp cores/pad/wave.cpp support/arena.cpp || exit 1
NAMES=$("$OUT/pad-test" names)
# shellcheck disable=SC2086
[ -z "$FIND" ] || { (cd "$OLDPWD" && "$LUAJIT" -e 'package.path = arg[1] .. "/lua/?.lua"
for i = 2, #arg do local w = assert(require("wavhead").read(arg[i])) print(arg[i], w.at, w.frames, w.format, w.channels, w.rate) end' -- "$SRC" $FIND |
	xargs "$OUT/pad-test" find); exit; }
if [ -n "$RENDER" ]; then
	"$LUAJIT" - "$NAMES" <<'LUA' | "$OUT/pad-test" play | {
	package.path = "lua/?.lua;cores/pad/lua/?.lua;" .. package.path
	local spec, S = require "pad", require "corespec"
	local _, by = S.params(S.complete(spec).voice)
	local places, count = {}, 0
	for name in arg[1]:gmatch "%S+" do places[name], count = count, count + 1 end
	local function number(path, voice)
		return S.to_engine(by[path].row, voice.values[path], places)
	end
	for _, v in ipairs(spec.banks[1].voices) do
		local voice, t = S.read_voice(spec, v, {}), {}
		for _, f in ipairs { { "shape", 1 }, { "place", 0.01 }, { "root", 1 }, { "bandwidth", 1 }, { "spread", 0.01 }, { "stretch", 0.001 },
				{ "tilt", 1 }, { "odd", 0.01 }, { "formants", 0.01 } } do t[#t + 1] = number("wave." .. f[1], voice) * f[2] end
		for name in arg[1]:gmatch "%S+" do t[#t + 1] = number(name, voice) end
		print((v.name:gsub(" ", "_")) .. " " .. table.concat(t, " "))
	end
LUA
	python3 -I -c 'import sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(sys.stdin.buffer.read()); w.close()' "$RENDER"; }
	exit
fi
"$OUT/pad-test" "${DAMAGED:-200}" || exit 1
"$OUT/pad-test" nomemory || exit 1
# (its loops, each against the plain lines)
g++ -O2 -std=c++14 -Wall -Wno-psabi $SAN -Iaudio -Icores/pad -o "$OUT/pad-loops-test" "$HERE/loops-test.cpp" || exit 1
"$OUT/pad-loops-test" || exit 1
# shellcheck disable=SC2086
"$LUAJIT" "$REPO/tools/corecheck.lua" . pad $NAMES || { echo "FAILED: its names"; exit 1; }
