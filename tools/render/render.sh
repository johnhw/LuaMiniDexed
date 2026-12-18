#!/bin/bash
#
# Renders a performance to a WAV file on the host, with MiniDexed's own
# engine and effects (render.cpp) and its own Lua modules (render.lua),
# so a sound can be designed and checked without a Pi. See render.lua for
# what it does and leaves out.
#
# Usage: tools/render/render.sh PERFORMANCE.lua SCORE.lua OUT.wav [KEY=VALUE...]
#   PERFORMANCE  a performance file (src/config/performance.lua, ...)
#   SCORE        what to play: a Lua file returning a list of events
#                (render.lua describes them)
#   KEY=VALUE    settings: tgs=16 (TGs), notes=32 (per TG), engine=msfa,
#                settings=FILE (a minidexed.lua: its effects and master
#                volume), solo=2,3 (only those TGs), quiet=1
#
# Needs g++, and the Synth_Dexed submodule checked out (a build clone:
# notes/build.md), and a host LuaJIT ($LUAJIT, default
# ~/build/luajit-host/src/luajit). The engine is built once into
# $TMPDIR/minidexed-render/ and again when a source changes.
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SRC=$REPO/src
DEXED=$REPO/Synth_Dexed
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
OUT=${TMPDIR:-/tmp}/minidexed-render
LIB=$OUT/librender.so

[ $# -ge 3 ] || { sed -n '2,/^set -e/p' "$0" | sed '$d; s/^# \{0,1\}//'; exit 2; }
[ -x "$LUAJIT" ] || { echo "render.sh: no host LuaJIT at $LUAJIT (notes/build.md)" >&2; exit 1; }
[ -f "$DEXED/src/fm_op_kernel.cpp" ] || { echo "render.sh: the Synth_Dexed submodule is not checked out" >&2; exit 1; }

# The patches, in the build's order (Synth_Dexed.mk)
PATCHES=()
for p in $(sed -n 's/^SYNTH_DEXED_PATCHES := $(foreach p,\([^,]*\),.*/\1/p' "$SRC/Synth_Dexed.mk"); do
	PATCHES+=("$SRC/patches/synth-dexed-$p.diff")
done
[ "$(sh "$SRC/patches/apply-synth-dexed.sh" "$DEXED" "${PATCHES[@]}")" = yes ] || {
	echo "render.sh: the Synth_Dexed patches do not apply" >&2
	exit 1
}

SOURCES=("$HERE/render.cpp" "$SRC/core/effects.cpp" "$SRC/audio/effect_platervbstereo.cpp"
	 "$SRC/audio/effect_dattorro.cpp" "$SRC/audio/effect_delay.cpp" "$SRC/audio/effect_chorus.cpp"
	 "$SRC/audio/effect_eq.cpp" "$SRC/audio/effect_stereo.cpp" "$SRC/audio/effect_compressor.cpp")
for f in "$DEXED"/src/*.cpp; do SOURCES+=("$f"); done
STAMP=$(cat "${SOURCES[@]}" "$HERE"/hostinc/*.h "$HERE"/hostinc/circle/*.h "$DEXED"/src/*.h | md5sum | cut -c1-16)
if [ ! -f "$LIB" ] || [ "$(cat "$OUT/stamp" 2>/dev/null)" != "$STAMP" ]; then
	mkdir -p "$OUT"
	echo "render.sh: building the engine..." >&2
	g++ -O2 -std=c++14 -w -fPIC -shared -D__circle__ -DARM_ALLOW_MULTI_CORE -DRASPPI=4 \
		-I"$HERE/hostinc" -I"$DEXED/src" -I"$SRC/core" -I"$SRC/audio" -I"$SRC/support" \
		-o "$LIB" "${SOURCES[@]}"
	echo "$STAMP" > "$OUT/stamp"
fi

# (render.lua runs in src/, for its modules: the paths made absolute)
ARGS=()
for a in "$@"; do
	case "$a" in
	*=*) k=${a%%=*}; v=${a#*=}; [ "$k" = settings ] && v=$(realpath -m "$v"); ARGS+=("$k=$v") ;;
	*) ARGS+=("$(realpath -m "$a")") ;;
	esac
done
cd "$SRC"
exec "$LUAJIT" "$HERE/render.lua" "$LIB" "${ARGS[@]}"
