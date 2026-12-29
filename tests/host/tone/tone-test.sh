#!/bin/bash
#
# Host test of what a TG's notes go through together in every synth core (src/audio/tgtone.h: the
# filter and the compressor that the DX7 has): one side, and two alike, come out bit for bit as the
# DX7's does, at any setting; off, no sample is changed; the picture stays where it is; nothing clicks as a mode, an
# output or a switch changes; and any setting, moved, stays within bounds. Needs g++.
#
# Usage: tests/host/tone/tone-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_cores pad
g++ -O2 -std=c++14 -Wall -Wno-comment -Wno-unused-function -fsanitize=undefined,address -fno-sanitize-recover=all -D__circle__ -DRASPPI=4 \
	-I"$REPO/tools/render/hostinc" -I"$SRC/audio" -I"$SRC/core" -I"$SRC/support" -I"$OUT" -I"$SRC" \
	-o "$OUT/tone-test" "$HERE/tone-test.cpp" "$SRC/audio/tgtone.cpp" "$SRC/audio/tgfilter.cpp"
"$OUT/tone-test"
