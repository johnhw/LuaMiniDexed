#!/bin/bash
#
# Host test of the RTP-MIDI packet parser (src/net/applemidi.cpp, cut out of
# the source: the rest needs Circle's network): packets late, repeated or
# lost, a SysEx in segments, and 200000 mutated ones under the address and
# undefined-behaviour sanitizers. Needs g++.
#
# Usage: tests/host/applemidi/applemidi-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/applemidi-test.$$
mkdir -p "$OUT/circle"
trap 'rm -rf "$OUT"' EXIT
sed -n '/^#define htons/,/^CAppleMIDIParticipant::CAppleMIDIParticipant/p' "$SRC/net/applemidi.cpp" |
	sed '$d' > "$OUT/parser.inc"
cat > "$OUT/circle/types.h" <<-END
	#include <stdint.h>
	#include <stddef.h>
	typedef uint8_t u8;
	typedef uint16_t u16;
	typedef uint32_t u32;
	typedef uint64_t u64;
END
g++ -O1 -g -std=c++14 -Wall -Wno-unused -fsanitize=address,undefined -fno-sanitize=alignment \
	-fno-sanitize-recover=all -I"$OUT" -I"$SRC/net" -I"$SRC/midi" \
	-o "$OUT/applemidi-test" "$HERE/applemidi-test.cpp" "$SRC/net/rtpjournal.cpp" "$SRC/midi/midiparser.cpp"
"$OUT/applemidi-test"
