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
#   JOBS=N   N compilers at once (default: as many as there are processors)
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
SRC=$REPO/src
EMSDK=${EMSDK:-$HOME/build/emsdk}
command -v emcc >/dev/null || { [ -f "$EMSDK/emsdk_env.sh" ] && source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1; } || true
command -v emcc >/dev/null || { echo "build.sh: no Emscripten (no emcc on the PATH, nor $EMSDK/emsdk_env.sh):" \
	"tools/check-setup.sh --fetch release gets it, or notes/build.md (Emscripten)" >&2; exit 1; }
OUT=$HERE/out			# objects (not committed)
SITE=$HERE/../site		# what is served (committed)
mkdir -p "$OUT/obj" "$OUT/cores" "$SITE"
# (the other synths that the editor has: src/cores/, by their descriptions)
. "$REPO/tests/host/luajit.sh"
CORES=$("$LUAJIT" "$REPO/tools/export-editor-schema.lua" "$REPO" cores)
# shellcheck disable=SC2086
sh "$SRC/cores/cores.sh" "$SRC/cores" dexed $CORES > "$OUT/cores/cores.h"

DEXED=$SRC/cores/dexed/synth_dexed

# What both this and the tests' native engine compile; and what each core does, as its core.mk says
WASM=$HERE
. "$HERE/coremk.sh"
# (-ffile-prefix-map: the clone's path, in assert's messages, left out: the engine is the same from any clone)
FLAGS=(-O3 -I"$DEXED" "${ENGINE_FLAGS[@]}" -ffile-prefix-map="$REPO"=. -Wno-unused-command-line-argument)
SOURCES=("${ENGINE_FILES[@]}" "$HERE/core_dexed.cpp" "$SRC/cores/dexed/tonegenerator.cpp")
for f in dexed dx7note env exp2 fm_core fm_op_kernel freqlut lfo pitchenv porta sin \
	 EngineMkI EngineOpl EngineMsfa; do
	SOURCES+=("$DEXED/$f.cpp")
done

OBJS=() PIDS=()
compile() {	# FILE OBJECT [FLAG...]: in the background, JOBS at a time
	local f=$1 o=$OUT/obj/$2.o
	shift 2
	[ ${#PIDS[@]} -ge "${JOBS:-$(nproc)}" ] && { wait -n || exit 1; }
	# (EXTRA_FLAGS: of whoever builds, words)
	# shellcheck disable=SC2086
	case $f in
	# (an engine of a core's that is C stands alone: none of the host's flags or headers)
	*.c) emcc -O3 -std=c99 -ffile-prefix-map="$REPO"=. $EXTRA_FLAGS "$@" -MMD -c "$f" -o "$o" & ;;
	*) emcc "${FLAGS[@]}" $EXTRA_FLAGS "$@" -fno-exceptions -fno-rtti -MMD -c "$f" -o "$o" & ;;
	esac
	PIDS+=($!)
	OBJS+=("$o")
}
for f in "${SOURCES[@]}"; do compile "$f" "$(basename "${f%.*}")"; done
for c in $CORES; do
	read -ra DEFINES <<< "$(core_mk "$c" DEFINE)"
	FILES=$(core_files "$c")
	for f in $FILES; do compile "$f" "$(echo "${f#"$SRC/"}" | sed 's/\.[a-z]*$//; s|/|-|g')" "${DEFINES[@]}"; done
done
for p in "${PIDS[@]}"; do wait "$p" || { echo "build.sh: a file does not compile (above)" >&2; exit 1; }; done
# (the stack: a core that oversamples has blocks of up to 16 KB on it, four deep; Emscripten's is 64 KB)
em++ -O3 -o "$SITE/engine.mjs" "${OBJS[@]}" \
	-sSTACK_SIZE=256KB -sMODULARIZE -sEXPORT_ES6 -sENVIRONMENT=web,worker,node \
	-sALLOW_MEMORY_GROWTH -sEXPORTED_RUNTIME_METHODS=HEAPU8,HEAPF32,UTF8ToString \
	-sEXPORTED_FUNCTIONS=_malloc,_free
ls -la "$SITE"/engine.*

# What it was built from, for tests/engine-built-from.sh: the SHA-256 of each file of ours that was
# compiled or included (the compiler's own list; not config.h, which shim/config_wasm.h keeps from being compiled)
(cd "$REPO" && {
	sed 's/^[^:]*://; s/\\$//' "${OBJS[@]/%.o/.d}" | tr -s ' ' '\n' | grep . | xargs realpath --relative-base="$REPO" |
		grep -v '^/\|/out/\|^src/core/config\.h$'
	realpath --relative-base="$REPO" "$HERE/build.sh" "$HERE/coremk.sh"
} | LC_ALL=C sort -u | xargs sha256sum > "$HERE/built-from")
echo "built from $(wc -l < "$HERE/built-from") files"

# the Help tab: docs/patch_editor.md as HTML
python3 "$REPO/tools/md2html.py"

# and the pages in one file each, ../out
python3 "$REPO/tools/editor-single.py"
