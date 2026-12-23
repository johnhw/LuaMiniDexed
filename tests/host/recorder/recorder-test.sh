#!/bin/bash
#
# Host test of recording (notes/recording.md): the recorder, the WAV save
# and the run writer (see recorder-test.cpp), then a 16-bit file read with
# Python's wave as a second opinion on the header. Needs g++ and python3.
#
# Usage: tests/host/recorder/recorder-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$(cd "$HERE/../../../src" && pwd)
OUT=${TMPDIR:-/tmp}/recorder-test.$$
mkdir -p "$OUT"
trap 'rm -rf "$OUT"' EXIT

g++ -O2 -std=c++14 -Wall -I"$HERE/inc" -I"$SRC/audio" -I"$SRC/support" \
	-o "$OUT/recorder-test" "$HERE/recorder-test.cpp" "$SRC/audio/recorder.cpp" "$SRC/audio/eventlog.cpp" "$SRC/audio/wavsave.cpp"
"$OUT/recorder-test" "$OUT"
python3 - "$OUT/sine16.wav" <<'PY'
import sys, wave
w = wave.open(sys.argv[1])
ok = (w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()) == (2, 2, 48000, 4800)
frames = w.readframes(4800)
ok = ok and len(frames) == 4800 * 4
peak = max(abs(int.from_bytes(frames[i:i + 2], "little", signed=True)) for i in range(0, len(frames), 2))
ok = ok and 16300 <= peak <= 16400        # a sine at half scale
print("wave: %s (%d ch, %d bytes, %d Hz, %d frames, peak %d)" % ("ok" if ok else "FAILED",
      w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes(), peak))
sys.exit(0 if ok else 1)
PY
