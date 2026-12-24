#!/bin/bash
#
# Host test of f_replace (src/patches/circle-fatfs-replace.diff: an FTP
# upload in the place of the old file) on Circle's FatFs, as patched, the
# power cut at every write (see freplace-test.cpp). Needs g++ and the
# patched circle-stdlib.
#
# Usage: tests/host/freplace/freplace-test.sh
#
. "$(dirname "$0")/../lib.sh"
FAT=$CIRCLE/addon/fatfs
grep -q f_replace "$FAT/ff.h" 2>/dev/null || skip "Circle is not checked out and patched (qemu/build.sh)"

# Circle's FatFs, with f_mkfs and no mutexes
mkdir "$OUT/fatfs"
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/; s/^\(#define FF_FS_REENTRANT\).*/\1 0/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
gcc -O2 -w -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
g++ -O2 -std=c++14 -Wall -I"$OUT" -o "$OUT/freplace-test" "$HERE/freplace-test.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/freplace-test"
