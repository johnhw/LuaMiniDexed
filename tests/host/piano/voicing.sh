#!/bin/bash
# Makes src/cores/piano/voicing.h (voicing.cpp): after any change to what a note of the core piano sounds like at its defaults.
# No test. Three minutes. Needs g++.
. "$(dirname "$0")/../lib.sh"
cd "$SRC" || exit 1
need_cores piano
g++ -O3 -march=native -std=c++17 -w -DMAKE_VOICING -Icores/piano "${TGNotes[@]}" -I"$REPO/tests/host" -pthread -o "$OUT/voicing" \
	"$HERE/voicing.cpp" cores/piano/tonegenerator.cpp &&
"$OUT/voicing" > "$OUT/voicing.h" &&
mv "$OUT/voicing.h" cores/piano/voicing.h
