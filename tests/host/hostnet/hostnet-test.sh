#!/bin/bash
#
# Host test of the simulated Pi's sockets (tests/hostkernel/hostnet.cpp): their timeouts, as Circle's have them.
# See hostnet-test.cpp. Needs g++ and Circle's git history.
#
# Usage: tests/host/hostnet/hostnet-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle
"$PATCHES" copy circle "$OUT/circle" include lib addon/linux addon/fatfs
Flags=(-O1 -g -std=gnu++17 -w -fno-access-control -fno-rtti -D__circle__=1 -DRASPPI=3 -DAARCH=64 -DSTDLIB_SUPPORT=3 -DARM_ALLOW_MULTI_CORE
	-ffunction-sections -fdata-sections -I"$REPO/tests/hostkernel/inc" -I"$REPO/tests/hostkernel" -I"$OUT/circle/include" -I"$OUT/circle/addon")
O=()
for f in "$HERE/hostnet-test.cpp" "$REPO/tests/hostkernel/hostnet.cpp" "$OUT"/circle/lib/{string,net/ipaddress,net/netsocket}.cpp; do
	o=$OUT/$(basename "$f" .cpp).o
	g++ "${Flags[@]}" -c "$f" -o "$o"
	O+=("$o")
done
# (what the sockets do not use is left out: Circle's layers, which nothing here has)
g++ -Wl,--gc-sections -o "$OUT/hostnet-test" "${O[@]}"
timeout 60 "$OUT/hostnet-test"
