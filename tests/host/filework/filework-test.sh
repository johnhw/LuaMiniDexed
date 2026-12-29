#!/bin/bash
#
# Host test of the files that Lua's jobs read and write beside the main loop (see filework-test.cpp):
# src/support/filework.cpp as it is, on Circle's FatFs as patched, with the sanitizers. Needs g++ and Circle's git history.
#
# Usage: tests/host/filework/filework-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle
"$PATCHES" copy circle "$OUT/copy" addon/fatfs
FAT=$OUT/copy/addon/fatfs
mkdir -p "$OUT/fatfs"

# Circle's FatFs, with f_mkfs (its locks are the test's)
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
San=(-fsanitize=address,undefined -fno-sanitize-recover=undefined)
gcc -O2 -w -fsanitize=address -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
g++ -O2 -g -std=c++14 -Wall "${San[@]}" -I"$OUT" -I"$SRC/support" -o "$OUT/filework-test" \
	"$HERE/filework-test.cpp" "$SRC/support/filework.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
ASAN_OPTIONS=detect_stack_use_after_return=0 "$OUT/filework-test"
