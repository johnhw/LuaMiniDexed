#!/bin/bash
#
# Builds native.cpp with one synth core, from the sources that wasm/build.sh has of it, with this computer's g++: what the
# wasm's samples are compared with (cores.test.mjs, which runs this). Nothing if it is there and newer than they are.
#
# Usage: native.sh NAME     prints where the program is; exit status 2: no g++, or a
# submodule of the synth's is not here (said)
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
SRC=$REPO/src WASM=$REPO/patch_editor/wasm NAME=$1
OUT=$WASM/out/native/$NAME
command -v g++ >/dev/null || exit 2
if [ -f "$SRC/cores/$NAME/patches/series" ] && [ ! -e "$SRC/cores/$NAME/upstream/.git" ]; then
	echo "$NAME: its submodule is not checked out" >&2
	exit 2
fi
mkdir -p "$OUT/cores" "$OUT/emscripten"
if [ ! -x "$OUT/native" ] || [ -n "$(find "$SRC/audio" "$SRC/core" "$SRC/cores/$NAME" "$WASM"/*.* "$WASM/shim" "$HERE" -newer "$OUT/native" \
	\( -name '*.cpp' -o -name '*.h' -o -name '*.hpp' -o -name '*.cc' -o -name '*.diff' -o -name '*.sh' -o -name core.mk \) -print -quit)" ]; then
	sh "$SRC/cores/cores.sh" "$SRC/cores" "$NAME" > "$OUT/cores/cores.h"
	echo '#define EMSCRIPTEN_KEEPALIVE' > "$OUT/emscripten/emscripten.h"
	. "$WASM/coremk.sh"
	FILES=$(core_files "$NAME")
	read -ra DEFINES <<< "$(core_mk "$NAME" DEFINE)"
	rm -f "$OUT"/*.o
	cd "$OUT"
	# (-ffp-contract=off: wasm has no fused multiply and add either)
	# shellcheck disable=SC2086
	printf '%s\n' "$HERE/native.cpp" "$WASM/engine.cpp" "$SRC/core/synthengine.cpp" "$SRC/core/effects.cpp" "$SRC/audio/curves.cpp" "$SRC"/audio/effect_*.cpp $FILES |
		xargs -P 4 -n 4 g++ -c -O2 -w -ffp-contract=off -std=gnu++17 -D__circle__ "${DEFINES[@]}" -I"$WASM/shim" -I"$WASM/shim/cores" -include "$WASM/shim/config_wasm.h" \
		-I"$OUT" -I"$SRC" -I"$SRC/audio" -I"$SRC/audio/dsp/compat" -I"$SRC/core" -I"$SRC/support" >&2
	g++ -o native ./*.o -lm
fi
echo "$OUT/native"
