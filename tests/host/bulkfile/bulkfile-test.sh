#!/bin/bash
#
# Host test of CBulkFile (src/support/bulkfile.cpp) on Circle's FatFs, as
# patched (see bulkfile-test.cpp). Needs g++ and the built circle-stdlib.
#
# Usage: tests/host/bulkfile/bulkfile-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
FAT=$REPO/circle-stdlib/libs/circle/addon/fatfs
grep -q "FF_USE_EXPAND.*1" "$FAT/ffconf.h" 2>/dev/null || {
	echo "Circle is not checked out and patched (qemu/build.sh)"
	exit 77
}
OUT=${TMPDIR:-/tmp}/bulkfile-test.$$
mkdir -p "$OUT/fatfs"
trap 'rm -rf "$OUT"' EXIT

# Circle's FatFs, with f_mkfs and no mutexes
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/; s/^\(#define FF_FS_REENTRANT\).*/\1 0/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
gcc -O2 -w -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
g++ -O2 -std=c++14 -Wall -I"$OUT" -I"$REPO/src/support" -I"$REPO/src/audio" -o "$OUT/bulkfile-test" \
	"$HERE/bulkfile-test.cpp" "$REPO/src/support/bulkfile.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/bulkfile-test"
