#!/bin/bash
#
# Host test of the boot-loop guard and the boot's modes (support/bootguard.cpp,
# bootmode.cpp, keptram.cpp, as they are): each boot a process, the card's record and the
# RAM page kept between them (see bootguard-test.cpp). Needs g++.
#
# Usage: tests/host/bootguard/bootguard-test.sh
#
. "$(dirname "$0")/../lib.sh"

# (every header they include is the one that stands in for Circle and FatFs)
for h in $(sed -n 's/^#include <\(.*\)>.*/\1/p' "$SRC"/support/{bootguard,bootmode,keptram,blackbox}.{h,cpp} "$SRC/support/ramcard.h" | sort -u); do
	case $h in stddef.h|stdint.h|string.h|strings.h|exception) continue ;; esac
	mkdir -p "$OUT/inc/$(dirname "$h")"
	echo '#include "stub.h"' > "$OUT/inc/$h"
done
g++ -O1 -std=c++14 -Wall -I"$OUT/inc" -I"$HERE" -I"$SRC/support" -I"$SRC/core" -o "$OUT/bootguard-test" \
	"$HERE/bootguard-test.cpp" "$SRC/support/bootguard.cpp" "$SRC"/support/{bootmode,keptram,blackbox}.cpp
"$OUT/bootguard-test"
