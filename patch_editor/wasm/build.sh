#!/bin/bash
#
# Builds MiniDexed's sound for the browser, into ../site: engine.mjs and
# engine.wasm; and the Help tab, help.html (tools/md2html.py). The Pi's own
# code: src/cores/dexed (with its engine, synth_dexed/), the other synth cores that the
# editor has (each core.mk says what of it), src/core/synthengine.cpp,
# src/core/effects.cpp and src/audio; only engine.cpp and core_dexed.cpp (the C API) and shim/
# are the browser's. Needs Emscripten (emcc on PATH, or EMSDK, default
# ~/build/emsdk). built-from, beside this, says what the engine was built from.
#
# Usage: patch_editor/wasm/build.sh
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SRC=$REPO/src
EMSDK=${EMSDK:-$HOME/build/emsdk}
command -v emcc >/dev/null || source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1
OUT=$HERE/out			# objects (not committed)
SITE=$HERE/../site		# what is served (committed)
mkdir -p "$OUT/obj" "$OUT/cores" "$SITE"
# (the other synths that the editor has: src/cores/, by their descriptions)
. "$REPO/tests/host/luajit.sh"
CORES=$("$LUAJIT" "$REPO/tools/export-editor-schema.lua" "$REPO" cores)
rm -f "$OUT"/obj/*.o "$OUT"/obj/*.d	# (one of a file that is gone would be among what the engine is built from)
# shellcheck disable=SC2086
sh "$SRC/cores/cores.sh" "$SRC/cores" dexed $CORES > "$OUT/cores/cores.h"

DEXED=$SRC/cores/dexed/synth_dexed

FLAGS="-O3 -D__circle__ -I$HERE/shim -I$HERE/shim/cores -include $HERE/shim/config_wasm.h
	-I$DEXED -I$OUT -I$SRC -I$SRC/audio -I$SRC/audio/dsp/compat -I$SRC/core -I$SRC/support
	-Wno-unused-command-line-argument ${EXTRA_FLAGS}"
SOURCES="$HERE/engine.cpp $HERE/core_dexed.cpp $SRC/core/synthengine.cpp $SRC/cores/dexed/tonegenerator.cpp $SRC/core/effects.cpp
	$SRC/audio/curves.cpp
	$(ls "$SRC"/audio/effect_*.cpp | tr '\n' ' ')"
for f in PluginFx dexed dx7note env exp2 fm_core fm_op_kernel freqlut lfo pitchenv porta sin \
	 EngineMkI EngineOpl EngineMsfa; do
	SOURCES="$SOURCES $DEXED/$f.cpp"
done

# What each compiles its core.mk says
. "$HERE/coremk.sh"

OBJS=
compile() {	# FILE OBJECT [FLAG...]
	local f=$1 o=$OUT/obj/$2.o
	shift 2
	# shellcheck disable=SC2086
	emcc $FLAGS "$@" -std=gnu++17 -fno-exceptions -fno-rtti -MMD -c "$f" -o "$o"
	OBJS="$OBJS $o"
}
for f in $SOURCES; do compile "$f" "$(basename "${f%.*}")"; done
for c in $CORES; do
	read -ra DEFINES <<< "$(core_mk "$c" DEFINE)"
	FILES=$(core_files "$c")
	for f in $FILES; do compile "$f" "$(echo "${f#"$SRC/"}" | sed 's/\.[a-z]*$//; s|/|-|g')" "${DEFINES[@]}"; done
done
# shellcheck disable=SC2086
em++ -O3 -o "$SITE/engine.mjs" $OBJS \
	-sMODULARIZE -sEXPORT_ES6 -sENVIRONMENT=web,worker,node \
	-sALLOW_MEMORY_GROWTH -sEXPORTED_RUNTIME_METHODS=HEAPU8,HEAPF32,UTF8ToString \
	-sEXPORTED_FUNCTIONS=_malloc,_free
ls -la "$SITE"/engine.*

# What it was built from, for tests/engine-built-from.sh: the SHA-256 of each file of ours that was
# compiled or included (the compiler's own list; not config.h, which shim/config_wasm.h keeps from being compiled)
(cd "$REPO" && {
	sed 's/^[^:]*://; s/\\$//' "$OUT"/obj/*.d | tr -s ' ' '\n' | grep . | xargs realpath --relative-base="$REPO" |
		grep -v '^/\|/out/\|^src/core/config\.h$'
	realpath --relative-base="$REPO" "$HERE/build.sh" "$HERE/coremk.sh"
} | LC_ALL=C sort -u | xargs sha256sum > "$HERE/built-from")
echo "built from $(wc -l < "$HERE/built-from") files"

# the Help tab: docs/patch_editor.md as HTML
python3 "$REPO/tools/md2html.py"
