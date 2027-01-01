#!/bin/bash
#
# Builds the host kernel (Makefile here), one build at a time in a clone: two share Circle's copy, LuaJIT's and the
# made files in src/. Every script that wants the host kernel has it from this.
#
# Usage: tests/hostkernel/build.sh [MAKE'S ARGUMENTS]
#   HOSTCHECK=san     (environment) with the sanitizers, in out/san beside the plain one; anything else: the plain one
#   JOBS, SYNTH_CORE  (environment) how many compilers at once; the synth cores, as a build takes them
#
HERE=$(cd "$(dirname "$0")" && pwd)
SAN=()
[ "${HOSTCHECK:-}" != san ] || SAN=(SAN=1)
# (the lock is the Makefile itself: out/ may be deleted by it)
exec flock "$HERE/Makefile" make -s -C "$HERE/../../src" -f ../tests/hostkernel/Makefile -j"${JOBS:-$(nproc)}" "${SAN[@]}" "$@"
