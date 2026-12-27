#!/bin/bash
#
# Builds MiniDexed's sound for the browser, into ../site: engine.mjs and
# engine.wasm; and the Help tab, help.html (tools/md2html.py). The Pi's own
# code: Synth_Dexed with MiniDexed's patches (src/cores/dexed/patches/synth-dexed-*.diff,
# applied here as the Pi build applies them), src/cores/dexed, src/core/synthengine.cpp,
# src/core/effects.cpp and src/audio; only engine.cpp and core_dexed.cpp (the C API) and shim/
# are the browser's. Needs Emscripten (emcc on PATH, or EMSDK, default
# ~/build/emsdk) and git. built-from, beside this, says what the engine was built from.
#
# Usage: patch_editor/wasm/build.sh
#   SYNTH_DEXED  a Synth_Dexed checkout to use (default: the repository's
#                submodule if it is checked out, else a clone made at the
#                submodule's commit in ~/build/Synth_Dexed-editor)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SRC=$REPO/src
EMSDK=${EMSDK:-$HOME/build/emsdk}
command -v emcc >/dev/null || source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1
OUT=$HERE/out			# objects (not committed)
SITE=$HERE/../site		# what is served (committed)
mkdir -p "$OUT/obj" "$OUT/cores" "$SITE"
sh "$SRC/cores/cores.sh" "$SRC/cores" dexed > "$OUT/cores/cores.h"	# (the one synth core that is here)

# Synth_Dexed at the submodule's commit, with the patches
DEXED_ROOT=${SYNTH_DEXED:-}
if [ -z "$DEXED_ROOT" ]; then
	if [ -f "$REPO/src/cores/dexed/upstream/src/dexed.cpp" ]; then
		DEXED_ROOT=$REPO/src/cores/dexed/upstream
	else
		DEXED_ROOT=$HOME/build/Synth_Dexed-editor
		COMMIT=$(git -C "$REPO" ls-tree HEAD src/cores/dexed/upstream | awk '{print $3}')
		URL=$(git -C "$REPO" config -f .gitmodules submodule.Synth_Dexed.url)
		if [ ! -d "$DEXED_ROOT/.git" ]; then
			git clone -q "$URL" "$DEXED_ROOT"
		fi
		if [ "$(git -C "$DEXED_ROOT" rev-parse HEAD)" != "$COMMIT" ]; then
			git -C "$DEXED_ROOT" fetch -q origin
			git -C "$DEXED_ROOT" checkout -q -f "$COMMIT"
			rm -f "$(git -C "$DEXED_ROOT" rev-parse --git-path minidexed-patches)"
		fi
	fi
fi
PATCHES=()
for p in $(sed -n 's/^SYNTH_DEXED_PATCHES := $(foreach p,\([^,]*\),.*/\1/p' "$SRC/cores/dexed/core.mk"); do
	PATCHES+=("$SRC/cores/dexed/patches/synth-dexed-$p.diff")
done
[ "$(sh "$SRC/cores/dexed/apply-patches.sh" "$DEXED_ROOT" "${PATCHES[@]}")" = yes ] || {
	echo "the Synth_Dexed patches do not apply to $DEXED_ROOT" >&2
	exit 1
}
DEXED=$DEXED_ROOT/src

FLAGS="-O3 -D__circle__ -I$HERE/shim -include $HERE/shim/config_wasm.h
	-I$DEXED -I$OUT -I$SRC -I$SRC/audio -I$SRC/audio/dsp/compat -I$SRC/core -I$SRC/support
	-Wno-unused-command-line-argument ${EXTRA_FLAGS}"
SOURCES="$HERE/engine.cpp $HERE/core_dexed.cpp $SRC/core/synthengine.cpp $SRC/cores/dexed/tonegenerator.cpp $SRC/core/effects.cpp
	$SRC/audio/curves.cpp
	$SRC/audio/effect_platervbstereo.cpp $SRC/audio/effect_dattorro.cpp
	$SRC/audio/effect_delay.cpp $SRC/audio/effect_chorus.cpp $SRC/audio/effect_eq.cpp
	$SRC/audio/effect_stereo.cpp $SRC/audio/effect_compressor.cpp"
for f in PluginFx dexed dx7note env exp2 fm_core fm_op_kernel freqlut lfo pitchenv porta sin \
	 EngineMkI EngineOpl EngineMsfa; do
	SOURCES="$SOURCES $DEXED/$f.cpp"
done

OBJS=
for f in $SOURCES; do
	o=$OUT/obj/$(basename "${f%.*}").o
	# shellcheck disable=SC2086
	emcc $FLAGS -std=gnu++17 -fno-exceptions -fno-rtti -MMD -c "$f" -o "$o"
	OBJS="$OBJS $o"
done
# shellcheck disable=SC2086
em++ -O3 -o "$SITE/engine.mjs" $OBJS \
	-sMODULARIZE -sEXPORT_ES6 -sENVIRONMENT=web,worker,node \
	-sALLOW_MEMORY_GROWTH -sEXPORTED_RUNTIME_METHODS=HEAPU8,HEAPF32,UTF8ToString \
	-sEXPORTED_FUNCTIONS=_malloc,_free
ls -la "$SITE"/engine.*

# What it was built from, for tests/engine-built-from.sh: the SHA-256 of each file of ours that was
# compiled or included (the compiler's own list), and of the patches
(cd "$REPO" && {
	sed 's/^[^:]*://; s/\\$//' "$OUT"/obj/*.d | tr -s ' ' '\n' | grep . | xargs realpath --relative-base="$REPO" |
		grep -v '^/\|^src/cores/dexed/upstream/\|/out/'
	realpath --relative-base="$REPO" "${PATCHES[@]}" "$HERE/build.sh"
} | LC_ALL=C sort -u | xargs sha256sum > "$HERE/built-from")
echo "built from $(wc -l < "$HERE/built-from") files"

# the Help tab: docs/patch_editor.md as HTML
python3 "$REPO/tools/md2html.py"
