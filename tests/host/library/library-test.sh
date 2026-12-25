#!/bin/bash
#
# Host test of the library (src/lua/library.lua, zipfile.lua, the DX7's part dx7library.lua, and
# voices.lua's dumps, sidecars and favourites) on files made here: folders and zips of banks and
# single voices, damaged ones among them, what a Mac leaves, names in odd forms. The kernel's
# inflate.c unpacks the zips; the folders are this computer's.
#
# Usage: tests/host/library/library-test.sh [COLLECTION.zip]
#   COLLECTION.zip  a real one too: read, its voices counted here and by Python the same, and each
#                   250th played and compared
#
. "$(dirname "$0")/../lib.sh"
. "$REPO/tests/host/luajit.sh"

gcc -O2 -shared -fPIC -o "$OUT/inflate.so" -I"$REPO/src/support" "$REPO/src/support/inflate.c"
rm -rf "${OUT:?}/card"
python3 "$HERE/make-files.py" "$OUT/card" "$@"
"$LUAJIT" "$HERE/library-test.lua" "$REPO" "$OUT"
