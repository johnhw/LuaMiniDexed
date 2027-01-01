#!/bin/bash
#
# Every file that is made from another and committed is as tools/generate.lua makes it now: the settings' and the
# editor's schemas, the shipped minidexed.lua, what C++ has of the Lua and the Lua of C++, code page 437, the
# Help page, the pins' picture. And a generator that no longer understands its source stops, and says so.
#
# Usage: tests/host/generated.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
. "$HOST/luajit.sh"
"$LUAJIT" "$REPO/tools/generate.lua" --check "$REPO" || exit 1
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tools" "$T/src/lua/3rdparty" && cp "$REPO"/tools/gen*.lua "$T/tools/" && cp -r "$REPO/src/lua" "$REPO/src/core" "$REPO/src/audio" "$T/src/" && mkdir -p "$T/src/cores" && cp -r "$REPO/src/cores/dexed" "$REPO/src/cores/square" "$T/src/cores/"
STATUS=0
spoilt() {	# WHAT FILE SED: --kernel says that something is stale, or fails
	cp "$T/$2" "$T/kept"; sed -i "$3" "$T/$2"
	cmp -s "$T/kept" "$T/$2" && { echo "FAILED: $1: nothing was changed"; STATUS=1; }
	"$LUAJIT" "$T/tools/generate.lua" --check --kernel "$T" > "$T/log" 2>&1 && { echo "FAILED: $1 is not seen"; STATUS=1; }
	cp "$T/kept" "$T/$2"
}
spoilt "another default in C++" src/audio/effect_chorus.h 's/"rate", 0.05f, 5.0f, 0.6f/"rate", 0.05f, 5.0f, 0.7f/'
spoilt "a row with no text" src/audio/effect_chorus.h 's/, "Hz, the sweep")/)/'
spoilt "another default in the Lua" src/lua/configschema.lua '/"boot.usb_settle"/s/60,/61,/'
spoilt "a synth's parameter of another name" src/cores/square/lua/square.lua 's/"decay", "number"/"fall", "number"/'
spoilt "two parameters in another order" src/cores/square/params.h 's/"attack", "decay"/"decay", "attack"/'
[ $STATUS = 0 ] && echo "generated: all current"
exit $STATUS
