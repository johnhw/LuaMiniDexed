#!/bin/bash
#
# Makes reference.bin.gz again: what the original of src/cores/epiano/engine makes of the strikes and notes of cases.h, without the dither that
# it adds at the end. Only if cases.h changes. Needs gcc, and the original at the commit of engine/PROVENANCE.md.
#
# Usage: tests/host/epiano/reference.sh FRODHES
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd); ENGINE=$HERE/../../../src/cores/epiano/engine
FRODHES=$(cd "$1" && pwd)
grep -q "$(git -C "$FRODHES" rev-parse HEAD)" "$ENGINE/PROVENANCE.md" || { echo "$FRODHES is at another commit than engine/PROVENANCE.md says" >&2; exit 1; }
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
sed 's/\*p++ = (x + RH_DITH(r)) >> 5;/*p++ = x;/' "$FRODHES/firmware/src/rhodes.c" > "$W/rhodes-nodither.c"
grep -q '\*p++ = x;' "$W/rhodes-nodither.c"
cp "$ENGINE/epiano.h" "$W/knobs.h"
cp "$HERE/cases.h" "$HERE/reference.c" "$W"
gcc -O2 -w -DDINGHY_HOST -I"$W" -I"$FRODHES/firmware/src" -I"$FRODHES/firmware/gen" -o "$W/reference" "$W/reference.c" "$ENGINE/epiano.c" -lm
"$W/reference" | gzip -9n > "$HERE/reference.bin.gz"
ls -l "$HERE/reference.bin.gz"
