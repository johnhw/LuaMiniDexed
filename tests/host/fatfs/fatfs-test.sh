#!/bin/bash
#
# Host test of our changes to Circle's FatFs (see fatfs-test.cpp). Needs g++
# and Circle checked out and patched.
#
# Usage: tests/host/fatfs/fatfs-test.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../../.." && pwd)
FAT=${FAT:-$REPO/circle-stdlib/libs/circle/addon/fatfs}
grep -q "f_replace" "$FAT/ff.h" 2>/dev/null || {
	echo "Circle is not checked out and patched (qemu/build.sh)"
	exit 77
}
OUT=${TMPDIR:-/tmp}/fatfs-test.$$
mkdir -p "$OUT/fatfs"
trap 'rm -rf "$OUT"' EXIT

# Circle's FatFs, with f_mkfs (its locks are the test's)
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
gcc -O2 -w -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
g++ -O2 -std=c++14 -Wall -I"$OUT" -o "$OUT/fatfs-test" "$HERE/fatfs-test.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
"$OUT/fatfs-test"
