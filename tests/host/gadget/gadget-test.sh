#!/bin/bash
#
# Host test of the Pi as a USB MIDI device (usb.gadget), which QEMU has no
# controller for: Circle's gadget code with circle-usb-xgadget.diff, against a
# made-up controller and computer; see gadget-test.cpp. Needs g++ and Circle's
# git history.
#
# Usage: tests/host/gadget/gadget-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

git -C "$CIRCLE" archive HEAD include lib/usb lib/string.cpp lib/numberpool.cpp lib/ptrlist.cpp \
	lib/devicenameservice.cpp lib/device.cpp | tar x -C "$OUT"
git -C "$OUT" init -q
for p in "$REPO"/src/patches/circle-usb-*.diff "$REPO"/src/patches/circle-string-compare.diff; do
	git -C "$OUT" apply --include='lib/usb/*' --include='lib/string.cpp' --include='include/circle/*' "$p"
done

mkdir -p "$OUT/inc/circle/sched"
for h in assert circle/types circle/sysconfig circle/synchronize circle/spinlock circle/classallocator \
	 circle/alloc circle/new circle/memory circle/memio circle/stdarg circle/timer circle/interrupt \
	 circle/logger circle/debug circle/koptions circle/bcm2711 circle/bcm2835 circle/bcmpropertytags \
	 circle/machineinfo circle/util circle/sched/scheduler; do
	echo "#include \"$HERE/standins.h\"" > "$OUT/inc/$h.h"
done
U=$OUT/lib/usb
g++ -g -O1 -std=c++17 -w -fpermissive -fsanitize=address,undefined -D__circle__ -DRASPPI=4 -DAARCH=64 \
	-I"$OUT/inc" -I"$OUT/include" -o "$OUT/gadget-test" "$HERE/gadget-test.cpp" \
	"$U"/gadget/{dwusbgadget,dwusbgadgetendpoint,dwusbgadgetendpoint0,usbmidigadget,usbmidigadgetendpoint}.cpp \
	"$U/usbmidi.cpp" "$OUT"/lib/{string,numberpool,ptrlist,devicenameservice,device}.cpp

# (each case a process: Circle has one gadget)
export ASAN_OPTIONS=detect_leaks=0:alloc_dealloc_mismatch=0
failed=0
for i in 0 1 2 3 4 5 6 7; do
	"$OUT/gadget-test" $i || failed=1
	"$OUT/gadget-test" $i disabled || failed=1
done
exit $failed
