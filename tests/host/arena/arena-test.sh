#!/bin/bash
#
# The memory for large blocks (src/support/arena.h): arena-test.cpp. Needs g++.
#
# Usage: tests/host/arena/arena-test.sh
#
. "$(dirname "$0")/../lib.sh"
g++ -O2 -std=c++14 -Wall -Wextra -Werror -fsanitize=address,undefined -I"$SRC/support" -o "$OUT/arena-test" \
	"$HERE/arena-test.cpp" "$SRC/support/arena.cpp" && "$OUT/arena-test"
