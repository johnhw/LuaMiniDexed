#!/bin/bash
#
# Host test of src/net/rtpjournal.cpp: the notes off an RTP-MIDI recovery journal gives
# (M12), from messages built here, and 200000
# mutated ones under the address and undefined-behaviour sanitizers (a
# message is the network's: nothing in it may read out of bounds). Needs g++.
#
# Usage: tests/host/rtpjournal/rtpjournal-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/rtpjournal-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT
g++ -O1 -g -std=c++14 -Wall -fsanitize=address,undefined -fno-sanitize-recover=all -I"$SRC/net" \
	-o "$OUT/rtpjournal-test" "$HERE/rtpjournal-test.cpp" "$SRC/net/rtpjournal.cpp"
"$OUT/rtpjournal-test"
