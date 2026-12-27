#!/bin/bash
#
# Host test of CBulkFile (src/support/bulkfile.cpp) on Circle's FatFs, as
# patched (see bulkfile-test.cpp). Needs g++ and Circle's git history.
#
# Usage: tests/host/bulkfile/bulkfile-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle
"$PATCHES" copy circle "$OUT/circle" addon/fatfs
FAT=$OUT/circle/addon/fatfs
mkdir "$OUT/fatfs"

# Circle's FatFs, with f_mkfs and no mutexes
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/; s/^\(#define FF_FS_REENTRANT\).*/\1 0/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
gcc -O2 -w -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
g++ -O2 -std=c++14 -Wall -I"$OUT" -I"$REPO/src/support" -I"$REPO/src/audio" -o "$OUT/bulkfile-test" \
	"$HERE/bulkfile-test.cpp" "$REPO/src/support/bulkfile.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/bulkfile-test"
