#!/bin/bash
#
# The core sid's sound: our changes to reSID (src/patches/resid-*.diff) against reSID
# clocked every cycle, and the core on top of it (src/cores/sid). Its description's names
# are its C++'s. With RENDER=FILE.wav: only its factory voices, a phrase of each on the
# 6581 and then the 8580, to listen to; and each one's peak and loudness.
# Needs g++, a host LuaJIT and the submodule reSID.
#
# Usage: [RENDER=FILE.wav] tests/host/sid/sid-test.sh
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"
[ -f "$REPO/reSID/src/sid.h" ] || { echo "the submodule reSID is not checked out"; exit 77; }
cd "$SRC" || exit 1
[ "$(sh patches/apply-patches.sh ../reSID "$PWD"/patches/resid-{tables,render,notes}.diff)" = yes ] ||
	{ echo "FAILED: patches/resid-*.diff do not apply"; exit 1; }
need_cores sid
INC="-I$HERE/../tgqueue/inc -Icores/sid -I../reSID/src -I$REPO/tools/render/hostinc -Iaudio -Icore -Isupport -I$OUT -I."
RESID=$(ls ../reSID/src/*.cc | grep -v version)
# shellcheck disable=SC2086
g++ -O2 -std=c++14 -Wall -Wno-parentheses -fsanitize=undefined,address -fno-sanitize-recover=all $INC \
	-o "$OUT/sid-test" "$HERE/sid-test.cpp" cores/sid/tonegenerator.cpp $RESID || exit 1
if [ -n "$RENDER" ]; then
	"$LUAJIT" - "$("$OUT/sid-test" names)" <<'LUA' | "$OUT/sid-test" render | {
	package.path = "lua/?.lua;cores/sid/lua/?.lua;" .. package.path
	local spec, S = require "sid", require "corespec"
	local _, by = S.params(spec.voice)
	for _, v in ipairs(spec.banks[1].voices) do
		local voice, t = S.read_voice(spec, v, {}), {}
		for name in arg[1]:gmatch "%S+" do
			local x = voice.values[name]
			if type(x) == "string" then for i, c in ipairs(by[name].row.choices) do if c == x then x = i - 1 break end end end
			t[#t + 1] = x == nil and 0 or type(x) == "boolean" and (x and 1 or 0) or x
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
