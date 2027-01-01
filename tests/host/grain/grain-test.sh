#!/bin/bash
#
# The core grain (src/cores/grain): the sounds in memory (every form of file, a card that fails, no memory), and the grains: when they
# begin, from where, their pitch, level, side and shape, a script's own, any numbers at all; under the address and undefined behaviour
# sanitisers. Its description's names are its C++'s.
#	RENDER=FILE.wav		only the factory voices, a phrase of each, to listen to; and how loud each is
# Needs g++ and a host LuaJIT.
#
# Usage: [RENDER=...] tests/host/grain/grain-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores grain
SAN="-fsanitize=undefined,address -fno-sanitize-recover=all"
[ -z "$RENDER" ] || SAN=
# shellcheck disable=SC2086
g++ -O2 -std=c++17 -Wall -Wno-psabi -fno-access-control $SAN -I"$REPO/tests/host/sampler/inc" -Icores/grain "${TGNotes[@]}" -o "$OUT/grain-test" \
	"$HERE/grain-test.cpp" cores/grain/tonegenerator.cpp cores/grain/clip.cpp support/arena.cpp || exit 1
NAMES=$("$OUT/grain-test" names)
if [ -n "$RENDER" ]; then
	"$LUAJIT" - "$NAMES" <<'LUA' | "$OUT/grain-test" play | {
	package.path = "lua/?.lua;cores/grain/lua/?.lua;" .. package.path
	local spec, S = require "grain", require "corespec"
	local _, by = S.params(S.complete(spec).voice)
	local places, count = {}, 0
	for name in arg[1]:gmatch "%S+" do places[name], count = count, count + 1 end
	for _, v in ipairs(spec.banks[1].voices) do
		local voice, t = S.read_voice(spec, v, {}), {}
		for name in arg[1]:gmatch "%S+" do t[#t + 1] = name == "sound.file" and 0 or S.to_engine(by[name].row, voice.values[name], places) end
		print((v.name:gsub(" ", "_")) .. " " .. S.to_engine(by["sound.shape"].row, voice.values["sound.shape"], places) .. " " .. table.concat(t, " "))
	end
LUA
	python3 -I -c 'import sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(sys.stdin.buffer.read()); w.close()' "$RENDER"; }
	exit
fi
"$OUT/grain-test" || exit 1
# shellcheck disable=SC2086
"$LUAJIT" "$REPO/tools/corecheck.lua" . grain $NAMES || { echo "FAILED: its names"; exit 1; }
