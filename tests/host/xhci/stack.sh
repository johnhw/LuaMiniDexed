# tests/host/xhci/stack.sh: sourced (after ../lib.sh) by the tests that run Circle's whole USB stack in a made-up
# world (world.h):
#   circle_usb                 Circle's USB as we build it, in $OUT
#   stack TEST.cpp [SRC...]    the program $OUT/stack-test: TEST.cpp (scenes.h), the world, the stack, and these of ours
XHCI=$REPO/tests/host/xhci

circle_usb() {
	"$PATCHES" copy circle "$OUT" include lib/usb lib/input lib/fs lib/device.cpp lib/devicenameservice.cpp lib/macaddress.cpp \
		lib/netdevice.cpp lib/numberpool.cpp lib/ptrlist.cpp lib/string.cpp
}

stack() {
	local U=$OUT/lib/usb h
	# the stand-ins (standins.h) for the rest of Circle's headers
	mkdir -p "$OUT/inc/circle/sched" "$OUT/o"
	for h in assert circle/types circle/sysconfig circle/synchronize circle/spinlock circle/classallocator \
		 circle/alloc circle/new circle/memory circle/memio circle/stdarg circle/timer circle/interrupt \
		 circle/logger circle/debug circle/koptions circle/bcm2711 circle/bcm2835 circle/bcmpciehostbridge \
		 circle/bcmpropertytags circle/machineinfo circle/rp1int circle/util circle/sched/scheduler; do
		echo "#include \"$XHCI/standins.h\"" > "$OUT/inc/$h.h"
	done
	# The build leaves the same drivers out (tools/circle-build.sh), so not all are compiled. Its
	# NO_REPEAT_ENABLE is not taken over: the keyboard's own fault is ours to have mended
	. "$REPO/tools/circle-build.sh"
	local Flags=(${StackOptimize:--O1} -std=c++17 -w -fpermissive -D__circle__ -DRASPPI=4 -DAARCH=64
		$(printf '%s\n' "${CIRCLE_OPTIONS[@]}" | sed -n 's/^EXCLUDE_/-D&/p') "${StackFlags[@]}"
		-I"$OUT/inc" -I"$OUT/include" -I"$XHCI" -I"$OUT" -I"$SRC" -I"$SRC/audio" -I"$SRC/core" -I"$SRC/lua_support")
	ls "$XHCI/world.cpp" "$@" "$OUT"/lib/{device,devicenameservice,macaddress,netdevice,numberpool,ptrlist,string}.cpp \
		"$OUT"/lib/input/{keyboardbehaviour,keyboardbuffer,keymap,mouse}.cpp "$OUT"/lib/fs/{partition,partitionmanager}.cpp \
		"$U"/usb{device,configparser,function,hostcontroller,standardhub,request,endpoint,string,devicefactory}.cpp \
		"$U"/usb{hiddevice,keyboard,keyboard8bitdo,massdevice,floppydevice,midi,midihost,cdcethernet}.cpp "$U"/usbgamepad*.cpp \
		"$U"/{lan7800,smsc951x}.cpp "$U"/xhci*.cpp |
		grep -v xhcimmiospace |
		xargs -P "${JOBS:-$(nproc)}" -I{} sh -c 'g++ "$@" -c -o "$0/$(basename {} .cpp).o" {}' "$OUT/o" "${Flags[@]}"
	g++ "${StackFlags[@]}" -o "$OUT/stack-test" "$OUT"/o/*.o
}
