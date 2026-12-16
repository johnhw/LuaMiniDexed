#!/bin/bash
#
# Builds MiniDexed's sound for the browser: out/engine.mjs and engine.wasm,
# from Synth_Dexed (with MiniDexed's patches applied, as the Pi build does),
# src/audio and src/core/effects.cpp. Needs Emscripten (emcc on PATH, or
# EMSDK=~/build/emsdk).
#
# Usage: patch_editor/wasm/build.sh [SYNTH_DEXED_SRC]
#   SYNTH_DEXED_SRC  default: the QEMU build clone's (patched) Synth_Dexed/src
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../src" && pwd)
DEXED=${1:-$HOME/build/MiniDexed-qemu/Synth_Dexed/src}
EMSDK=${EMSDK:-$HOME/build/emsdk}
command -v emcc >/dev/null || source "$EMSDK/emsdk_env.sh" >/dev/null 2>&1
OUT=$HERE/out
mkdir -p "$OUT"

FLAGS="-O3 -D__circle__ -I$HERE/shim -include $HERE/shim/config_wasm.h
	-I$DEXED -I$SRC/audio -I$SRC/core -I$SRC/support
	-Wno-unused-command-line-argument ${EXTRA_FLAGS}"
SOURCES="$HERE/engine.cpp $SRC/core/effects.cpp
	$SRC/audio/effect_platervbstereo.cpp $SRC/audio/effect_dattorro.cpp
	$SRC/audio/effect_delay.cpp $SRC/audio/effect_chorus.cpp $SRC/audio/effect_eq.cpp"
for f in PluginFx dexed dx7note env exp2 fm_core fm_op_kernel freqlut lfo pitchenv porta sin \
	 EngineMkI EngineOpl EngineMsfa; do
	SOURCES="$SOURCES $DEXED/$f.cpp"
done
CSOURCES=	# (src/audio/arm_*.c: the Pi's output to its DAC, not used here)

OBJS=
for f in $SOURCES $CSOURCES; do
	o=$OUT/obj/$(basename "${f%.*}").o
	mkdir -p "$OUT/obj"
	case $f in
	*.cpp) std="-std=gnu++17 -fno-exceptions -fno-rtti" ;;
	*) std= ;;
	esac
	# shellcheck disable=SC2086
	emcc $FLAGS $std -c "$f" -o "$o"
	OBJS="$OBJS $o"
done
# shellcheck disable=SC2086
em++ -O3 -o "$OUT/engine.mjs" $OBJS \
	-sMODULARIZE -sEXPORT_ES6 -sENVIRONMENT=web,worker,node \
	-sALLOW_MEMORY_GROWTH -sEXPORTED_RUNTIME_METHODS=HEAPU8,HEAPF32,stringToNewUTF8 \
	-sEXPORTED_FUNCTIONS=_malloc,_free
ls -la "$OUT"/engine.*
