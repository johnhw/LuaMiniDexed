#!/bin/bash
# Makes ../voicing.h (voicing.cpp): after any change to what a note sounds like at its defaults. A few minutes. Needs g++.
set -e
cd "$(dirname "$0")/../../.."
OUT=$(mktemp -d)
trap 'rm -rf "$OUT"' EXIT
Host=(-I../tests/host/tgqueue/inc -I../tools/render/hostinc -Iaudio -Icore -Isupport -I. -I../tests/host)
# shellcheck disable=SC2207
Host+=($(sh audio/sources.sh tg))
g++ -O3 -march=native -std=c++17 -w -DMAKE_VOICING -Icores/piano "${Host[@]}" -pthread -o "$OUT/voicing" \
	cores/piano/tools/voicing.cpp cores/piano/tonegenerator.cpp
"$OUT/voicing" > "$OUT/voicing.h"
mv "$OUT/voicing.h" cores/piano/voicing.h
