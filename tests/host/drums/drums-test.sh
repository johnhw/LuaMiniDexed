#!/bin/bash
#
# The core drums (src/cores/drums): which drum a key plays and its layers, its pitch at any rate, its bend, how fast and by which curve it dies away,
# the filter and its sweep, chokes, claps, pans, one drum over the keyboard, any numbers at all; under the address and undefined behaviour sanitisers. Its
# description's names are its C++'s.
#	RENDER=FILE.wav		only the factory kits, each drum and then a beat, to listen to; and each drum's peak / loudness
# Needs g++ and a host LuaJIT.
#
# Usage: [RENDER=...] tests/host/drums/drums-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
cd "$SRC" || exit 1
need_cores drums
SAN="-fsanitize=undefined,address -fno-sanitize-recover=all"
[ -z "$RENDER" ] || SAN=
# shellcheck disable=SC2086
g++ -O2 -std=c++17 -Wall -Wno-psabi $SAN -Icores/drums "${TGNotes[@]}" -o "$OUT/drums-test" "$HERE/drums-test.cpp" cores/drums/tonegenerator.cpp || exit 1
NAMES=$("$OUT/drums-test" names) || { echo "FAILED: a name after the last"; exit 1; }
if [ -n "$RENDER" ]; then
	"$LUAJIT" - "$NAMES" <<'LUA' | "$OUT/drums-test" play | {
	package.path = "lua/?.lua;cores/drums/lua/?.lua;" .. package.path
	local spec, S = require "drums", require "corespec"
	local _, by = S.params(S.complete(spec).voice)
	local places, count = {}, 0
	for name in arg[1]:gmatch "%S+" do places[name], count = count, count + 1 end
	for _, v in ipairs(spec.banks[1].voices) do
		local voice, t = S.read_voice(spec, v, {}), {}
		for name in arg[1]:gmatch "%S+" do t[#t + 1] = S.to_engine(by[name].row, voice.values[name], places) end
		print((v.name:gsub(" ", "_")) .. " " .. table.concat(t, " "))
	end
LUA
	python3 -I -c 'import sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(sys.stdin.buffer.read()); w.close()' "$RENDER"; }
	exit
fi
"$OUT/drums-test" || exit 1
# shellcheck disable=SC2086
"$LUAJIT" "$REPO/tools/corecheck.lua" . drums $NAMES || { echo "FAILED: its names"; exit 1; }
