#!/bin/bash
#
# Host test of the network: Circle's TCP/IP stack with our patches
# (circle-tcp-*.diff, circle-tcpip-robust.diff), and our FTP server, telnet
# console and RTP-MIDI on top of it, against a simulated host that sends
# Ethernet frames, under the address sanitizer: damaged packets, clients that
# vanish, reset or are killed at any moment, lost packets, hosts that do not
# answer, a new address. Each case is a process of its own: an assert, which
# halts a Pi, fails it. Needs g++.
#
# Usage: tests/host/tcpip/tcpip-test.sh [CASE...]
#        tests/host/tcpip/tcpip-test.sh fuzz SEED...   more of the random clients
#        LOG=1 shows the log
#
. "$(dirname "$0")/../lib.sh"
need_circle

# Circle as the build has it
mkdir "$OUT/circle" "$OUT/inc" "$OUT/inc/circle" "$OUT/inc/circle/sched" "$OUT/inc/circle/net" "$OUT/inc/fatfs" "$OUT/o"
git -C "$CIRCLE" archive HEAD include lib addon | tar x -C "$OUT/circle"
for p in "$SRC"/patches/circle-*.diff; do
	(cd "$OUT/circle" && git apply "$p") || { echo "FAILED: $p does not apply"; exit 1; }
done
for h in circle/{types,string,util,timer,logger,device,spinlock,synchronize,sysconfig,bcmrandom,bcm54213,macb,alloc}.h \
	 circle/sched/{task,scheduler}.h circle/net/phytask.h fatfs/ff.h luaapi.h luaengine.h bootmode.h; do
	echo '#include "circle-host.h"' > "$OUT/inc/$h"
done

Flags=(-O1 -g -std=c++17 -w -DRASPPI=3 -DARM_ALLOW_MULTI_CORE -fsanitize=address -fno-omit-frame-pointer
	-I"$OUT/inc" -I"$HERE" -I"$OUT/circle/include" -I"$SRC/net" -I"$SRC/midi")
L=$OUT/circle/lib
{
	ls "$L"/net/{arphandler,checksumcalculator,icmphandler,igmphandler,ipaddress,linklayer,netconfig,netdevlayer}.cpp
	ls "$L"/net/{networklayer,netqueue,netsocket,routecache,retransmissionqueue,retranstimeoutcalc,socket}.cpp
	ls "$L"/net/{tcpconnection,tcprejector,transportlayer,udpconnection,netconnection,netsubsystem,nettask,dhcpclient}.cpp
	ls "$L"/{sched/synchronizationevent,macaddress,netdevice,ptrarray}.cpp
	ls "$SRC"/net/{ftpworker,ftpdaemon,telnet,applemidi,rtpjournal}.cpp "$SRC/midi/midiparser.cpp"
	ls "$HERE"/*.cpp
} | xargs -P 8 -I{} sh -c 'o=$1/o/$(basename "$2" .cpp).o; shift 2; exec g++ "$@" -c {} -o "$o"' sh "$OUT" {} "${Flags[@]}"
g++ -fsanitize=address "$OUT"/o/*.o -o "$OUT/tcpip-test"
export ASAN_OPTIONS=detect_leaks=0:alloc_dealloc_mismatch=0	# (Circle's delete of an array)
if ! "$OUT/tcpip-test" "$@" 2> "$OUT/errors"; then
	grep -v "ASan \|^False pos\|^For details\|^$" "$OUT/errors" | grep -v "libsanitizer" | head -100
	exit 1
fi
