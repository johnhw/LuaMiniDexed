#!/bin/bash
#
# A synth core heard on this computer, in seconds, without a kernel or a Pi: each of its factory
# voices plays the same phrase, one after another, into a WAV; and the peak of each is said, and
# what is wrong with it: silent, clipping, a sample that is no number. For a core that is its own C++,
# with an engine/ or none (as the square is, and what tools/new-core.sh makes); the SID, the sampler and the pad are heard by their
# host tests (RENDER=FILE.wav tests/host/NAME/NAME-test.sh).
#
# Usage: tools/hear/hear.sh NAME [OUT.wav]		(default: NAME.wav, here)
#
set -e
NAME=$1
WAV=$(realpath -m "${2:-$NAME.wav}")
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
[ -n "$NAME" ] && [ -f "$REPO/src/cores/$NAME/core.mk" ] || { sed -n '3,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0"; exit 1; }
. "$REPO/tests/host/luajit.sh"
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
cd "$REPO/src"
mkdir "$OUT/cores"
sh cores/cores.sh cores "$NAME" > "$OUT/cores/cores.h"
SOURCES=$(ls cores/"$NAME"/*.cpp | grep -v 'coreapi\.cpp$')
for f in cores/"$NAME"/engine/*.c cores/"$NAME"/engine/*.cpp; do
	[ -f "$f" ] || continue
	case $f in *.c) CC="gcc -std=c99" ;; *) CC="g++ -std=c++14" ;; esac
	$CC -O2 -Wall -c -o "$OUT/$(basename "$f").o" "$f"
	SOURCES="$SOURCES $OUT/$(basename "$f").o"
done
# shellcheck disable=SC2086
g++ -O2 -std=c++14 -Wall -DCORE="$NAME" -I"$REPO/tests/host/tgqueue/inc" -Icores/"$NAME" -I"$REPO/tools/render/hostinc" -Iaudio -Icore -Isupport \
	-I"$OUT" -I. -o "$OUT/hear" "$HERE/hear.cpp" audio/overdrive.cpp $SOURCES
# shellcheck disable=SC2046
"$LUAJIT" "$REPO/tools/corecheck.lua" . "$NAME" $("$OUT/hear" names)
"$LUAJIT" - "$NAME" "$("$OUT/hear" names)" <<'LUA' | "$OUT/hear" "$WAV"
package.path = ("lua/?.lua;cores/%s/lua/?.lua;"):format(arg[1]) .. package.path
local spec, corespec = require(arg[1]), require "corespec"
local _, by = corespec.params(corespec.complete(spec).voice)
local own = {}
for _, row in ipairs(spec.tg or {}) do own[row[1]] = row end
local places, count = {}, 0
for path in arg[2]:gmatch "%S+" do places[path], count = count, count + 1 end
for _, bank in ipairs(spec.banks or {}) do
	for _, t in ipairs(bank.voices) do
		local voice, line = corespec.read_voice(spec, t, {}), { (t.name:gsub("%s", "_")) }
		for path in arg[2]:gmatch "%S+" do
			local row = own[path] or by[path].row
			line[#line + 1] = ("%.9g"):format(corespec.to_engine(row, own[path] and row[3] or voice.values[path], places))
		end
		print(table.concat(line, " "))
	end
end
LUA
echo "$WAV"
