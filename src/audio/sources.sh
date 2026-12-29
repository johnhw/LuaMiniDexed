#!/bin/sh
#
# The C++ here that sound is made with, for all who compile it: src/Makefile, the patch editor's engine
# (patch_editor/wasm/coremk.sh), the renderer (tools/render) and the host tests (tests/host/lib.sh). The effects,
# effect_*.cpp, are found by their name, and the rest of the folder is the kernel's alone.
#
# Usage: sh sources.sh fx       what a TG's notes go through: the DX7's too
#        sh sources.sh tg       and any other synth core's (tgnotes.h)
#        sh sources.sh engine   and the engine's own (core/synthengine.cpp)
#   each on a line, with the path that this file was called by
#
fx="overdrive tgfilter"
tg="$fx tgtone"
engine="curves $tg"
case $1 in
fx|tg|engine) eval "names=\$$1" ;;
*) echo "sources.sh: fx, tg or engine" >&2; exit 1 ;;
esac
for name in $names; do echo "$(dirname "$0")/$name.cpp"; done
