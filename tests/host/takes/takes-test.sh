#!/bin/bash
#
# Host test of recordings written while they are played (see takes-test.cpp): the recorder, src/core/takewriter.cpp and
# src/support/growfile.cpp as they are, on Circle's FatFs as patched, with the sanitizers. Needs g++ and Circle's
# git history.
#
# Usage: tests/host/takes/takes-test.sh [long]     (long: the power cut after every sector, not some)
#
. "$(dirname "$0")/../lib.sh"
need_circle
"$PATCHES" copy circle "$OUT/copy" addon/fatfs
FAT=$OUT/copy/addon/fatfs
mkdir -p "$OUT/fatfs" "$OUT/circle"

# Circle's FatFs, with f_mkfs (its locks are the test's)
cp "$FAT"/{ff.c,ff.h,ffunicode.c,diskio.h} "$OUT/fatfs/"
sed 's/^\(#define FF_USE_MKFS\).*/\1 1/' "$FAT/ffconf.h" > "$OUT/fatfs/ffconf.h"
cp "$HERE/../recorder/inc/circle/synchronize.h" "$OUT/circle/"
cat > "$OUT/circle/logger.h" << 'EOF'
#pragma once
#define LOGMODULE(name)
#define LOGWARN(...)	((void) 0)
EOF
gcc -O2 -w -c "$OUT/fatfs/ffunicode.c" -o "$OUT/ffunicode.o"
San=(-fsanitize=address,undefined -fno-sanitize-recover=undefined)
gcc -O2 -w -fsanitize=address -c "$OUT/fatfs/ff.c" -o "$OUT/ff.o"
g++ -O2 -g -std=c++14 -Wall -Wno-misleading-indentation "${San[@]}" -Wl,--wrap=f_unlink -I"$OUT" -I"$SRC/core" -I"$SRC/support" -I"$SRC/audio" -o "$OUT/takes-test" \
	"$HERE/takes-test.cpp" "$SRC/core/takewriter.cpp" "$SRC/core/takenote.cpp" "$SRC/core/savewriter.cpp" "$SRC/support/growfile.cpp" \
	"$SRC/support/bulkfile.cpp" "$SRC/audio/recorder.cpp" \
	"$SRC/audio/wavsave.cpp" "$OUT/ff.o" "$OUT/ffunicode.o"
seq 9 | xargs -P "${JOBS:-$((($(nproc) + 1) / 2))}" -I{} "$OUT/takes-test" {} "$@"
echo passed
