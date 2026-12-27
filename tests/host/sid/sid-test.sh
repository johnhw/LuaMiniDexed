#!/bin/bash
#
# The core sid's sound: our changes to reSID (src/cores/sid/patches/resid-*.diff) against reSID
# clocked every cycle, and the core on top of it (src/cores/sid). Its description's names
# are its C++'s. With RENDER=FILE.wav: only its factory voices, a phrase of each on the
# 6581 and then the 8580, to listen to; and each one's peak and loudness.
# Needs g++, a host LuaJIT and the submodule reSID.
#
# Usage: [RENDER=FILE.wav] tests/host/sid/sid-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
[ -f "$REPO/src/cores/sid/upstream/src/sid.h" ] || { echo "the submodule reSID is not checked out"; exit 77; }
cd "$SRC" || exit 1
[ "$(sh cores/apply-patches.sh cores/sid/upstream "$PWD"/cores/sid/patches/resid-{tables,render,notes}.diff)" = yes ] ||
	{ echo "FAILED: cores/sid/patches/resid-*.diff do not apply"; exit 1; }
need_cores sid
INC="-I$HERE/../tgqueue/inc -Icores/sid -Icores/sid/upstream/src -I$REPO/tools/render/hostinc -Iaudio -Icore -Isupport -I$OUT -I."
RESID=$(ls cores/sid/upstream/src/*.cc | grep -v version)
# shellcheck disable=SC2086
g++ -O2 -std=c++14 -Wall -Wno-parentheses -fsanitize=undefined,address -fno-sanitize-recover=all $INC \
	-o "$OUT/sid-test" "$HERE/sid-test.cpp" cores/sid/tonegenerator.cpp $RESID || exit 1
if [ -n "$RENDER" ]; then
	"$LUAJIT" - "$("$OUT/sid-test" names)" <<'LUA' | "$OUT/sid-test" render | {
	package.path = "lua/?.lua;cores/sid/lua/?.lua;" .. package.path
	local spec, S = require "sid", require "corespec"
	local _, by = S.params(S.complete(spec).voice)
	local places, count = {}, 0
	for name in arg[1]:gmatch "%S+" do places[name], count = count, count + 1 end
	for _, v in ipairs(spec.banks[1].voices) do
		local voice, t = S.read_voice(spec, v, {}), {}
		for name in arg[1]:gmatch "%S+" do
			t[#t + 1] = by[name] and S.to_engine(by[name].row, voice.values[name], places) or 0	-- (the chip)
		end
		print((v.name:gsub(" ", "_")) .. " " .. table.concat(t, " "))
	end
LUA
	python3 -I -c 'import sys, wave
w = wave.open(sys.argv[1], "wb"); w.setnchannels(1); w.setsampwidth(2); w.setframerate(48000)
w.writeframes(sys.stdin.buffer.read()); w.close()' "$RENDER"; }
	exit
fi
"$OUT/sid-test" || exit 1
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . sid $("$OUT/sid-test" names) || { echo "FAILED: its names"; exit 1; }
