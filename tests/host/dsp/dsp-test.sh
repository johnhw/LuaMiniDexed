#!/bin/bash
#
# Host test of the loops over samples (src/audio/dsp): the plain ones, with src/audio/dsp/selftest.h
# (lengths, places in memory, buffers in place, nothing written or read past the end, the edges of
# the whole numbers), and the mixer's pan. (Those by hand for a 64-bit Pi are checked in
# the kernel: tests/lua/dsp.lua.) With the address sanitizer, and as a 32-bit Pi's compiler
# may do it, in vectors.
#
# Usage: tests/host/dsp/dsp-test.sh
#
. "$(dirname "$0")/../lib.sh"

for flags in "-O1 -fsanitize=address,undefined,float-cast-overflow -fno-sanitize-recover=all" "-O3 -march=native"; do
	# shellcheck disable=SC2086
	g++ -std=c++14 -Wall -Wextra $flags -I"$SRC/audio" -o "$OUT/dsp-test" "$HERE/dsp-test.cpp"
	"$OUT/dsp-test"
done
