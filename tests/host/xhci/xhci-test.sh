#!/bin/bash
#
# Host tests of our changes to Circle's USB (circle-usb-*.diff) as a Pi 4 has it,
# whose controller QEMU does not have (notes/upstream_patches.md), against a
# controller made up from the xHCI specification:
#   xhci-test.cpp   the endpoint, ring and command code. After an error, a
#                   transfer or a command that hangs, the next ones work, with
#                   the right data toggle, nothing left behind.
#   plug-test.cpp   the whole stack, from the hub to the devices' drivers:
#                   plugged, knocked, failing, hanging, badly made.
# Needs g++ and Circle's git history.
#
# Usage: tests/host/xhci/xhci-test.sh [N]
#   N   only that run of plug-test's (its failures give the number), with its log
#
. "$(dirname "$0")/../lib.sh"
need_circle

Lib="lib/usb lib/input lib/fs lib/device.cpp lib/devicenameservice.cpp lib/macaddress.cpp
	lib/netdevice.cpp lib/numberpool.cpp lib/ptrlist.cpp lib/string.cpp"
git -C "$CIRCLE" archive HEAD include $Lib | tar x -C "$OUT"
git -C "$OUT" init -q
for p in "$REPO"/src/patches/circle-usb-*.diff "$REPO"/src/patches/circle-string-compare.diff; do
	git -C "$OUT" apply --include='lib/usb/*' --include='lib/input/*' --include='lib/netdevice.cpp' \
		--include='lib/string.cpp' --include='include/circle/*' "$p"
done
U=$OUT/lib/usb
g++ -g -O1 -std=c++17 -w -fpermissive -fsanitize=address,undefined -D__circle__ -DRASPPI=4 -DAARCH=64 -DUSE_XHCI_INTERNAL \
	-I"$HERE/inc" -I"$OUT/include" -o "$OUT/xhci-test" "$HERE/xhci-test.cpp" \
	"$U/xhciendpoint.cpp" "$U/xhciring.cpp" "$U/xhcicommandmanager.cpp" "$U/usbrequest.cpp"
[ $# -gt 0 ] || "$OUT/xhci-test"

# ---- plug-test: the stand-ins (standins.h) for the rest of Circle's headers
mkdir -p "$OUT/inc/circle/sched"
for h in assert circle/types circle/sysconfig circle/synchronize circle/spinlock circle/classallocator \
	 circle/alloc circle/new circle/memory circle/memio circle/stdarg circle/timer circle/interrupt \
	 circle/logger circle/debug circle/koptions circle/bcm2711 circle/bcm2835 circle/bcmpciehostbridge \
	 circle/bcmpropertytags circle/machineinfo circle/rp1int circle/util circle/sched/scheduler; do
	echo "#include \"$HERE/standins.h\"" > "$OUT/inc/$h.h"
done
# The build leaves the same drivers out (tools/circle-build.sh), so not all are compiled. Its
# NO_REPEAT_ENABLE is not taken over: the keyboard's own fault is ours to have mended
. "$REPO/tools/circle-build.sh"
Flags=(-O1 -std=c++17 -w -fpermissive -D__circle__ -DRASPPI=4 -DAARCH=64
	$(printf '%s\n' "${CIRCLE_OPTIONS[@]}" | sed -n 's/^EXCLUDE_/-D&/p') -I"$OUT/inc" -I"$OUT/include" -I"$HERE")
mkdir "$OUT/o"
ls "$HERE"/{world,plug-test}.cpp "$OUT"/lib/{device,devicenameservice,macaddress,netdevice,numberpool,ptrlist,string}.cpp \
	"$OUT"/lib/input/{keyboardbehaviour,keyboardbuffer,keymap,mouse}.cpp "$OUT"/lib/fs/{partition,partitionmanager}.cpp \
	"$U"/usb{device,configparser,function,hostcontroller,standardhub,request,endpoint,string,devicefactory}.cpp \
	"$U"/usb{hiddevice,keyboard,massdevice,floppydevice,midi,midihost,cdcethernet}.cpp "$U"/usbgamepad*.cpp \
	"$U"/{lan7800,smsc951x}.cpp "$U"/xhci*.cpp |
	grep -v xhcimmiospace |
	xargs -P "$(nproc)" -I{} sh -c 'g++ "$@" -c -o "$0/$(basename {} .cpp).o" {}' "$OUT/o" "${Flags[@]}"
g++ -o "$OUT/plug-test" "$OUT"/o/*.o
"$OUT/plug-test" "$@"
