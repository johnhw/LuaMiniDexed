#!/bin/bash
#
# Host test of the black box (support/blackbox.cpp, as it is), with the page of a 64-bit Pi and a
# 32-bit one's: what a reset leaves is read back; both rings and the log going round;
# repeats; and bits changed in the page, under the sanitizers (blackbox-test.cpp). Needs g++.
#
# Usage: tests/host/blackbox/blackbox-test.sh
#
. "$(dirname "$0")/../lib.sh"

# (Circle's headers: the boot guard's stand-in)
for h in $(sed -n 's/^#include <\(.*\)>.*/\1/p' "$SRC"/support/{blackbox,keptram,bootguard}.{h,cpp} | sort -u); do
	case $h in stddef.h|string.h|strings.h|exception) continue ;; esac
	mkdir -p "$OUT/inc/$(dirname "$h")"
	echo '#include "stub.h"' > "$OUT/inc/$h"
done
for page in 65536 4096; do
	g++ -O1 -g -std=c++14 -Wall -fsanitize=address,undefined -DPAGE_SIZE=$page -I"$OUT/inc" -I"$HERE/../bootguard" \
		-I"$SRC/support" -I"$SRC/core" -o "$OUT/blackbox-test" "$HERE/blackbox-test.cpp" "$SRC"/support/{blackbox,keptram}.cpp
	ASAN_OPTIONS=detect_leaks=0 "$OUT/blackbox-test" || exit 1	# (Install is once a boot: its copy stays)
done
