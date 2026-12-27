#!/bin/bash
#
# Sound to a USB audio interface: our driver (src/audio/usbsound.cpp) through Circle's whole USB stack, on the made-up
# controller of the test xhci, to made-up interfaces with the descriptors of real ones (devices/, from what people have
# published): audio-test.cpp says what is tried, and format-test.cpp how those descriptors are read alone. What no test here can show: a real controller, and a real interface.
#
# Usage: tests/host/usbaudio/usbaudio-test.sh [long] [N]
#   long   an hour's sound counted at each rate and for each kind, and many more of the rest (the test usbaudio-long)
#   N      only that run (a failure gives its number), with its log
#
. "$(dirname "$0")/../lib.sh"
need_circle
. "$HERE/../xhci/stack.sh"
circle_usb
need_cores dexed

if [ -z "$1" ] || [ "$*" = long ]; then
	g++ -g -O1 -std=c++17 -Wall -fsanitize=address,undefined -fno-sanitize-recover=all -I"$SRC/audio" -o "$OUT/format-test" \
		"$HERE/format-test.cpp" "$SRC/audio/usbaudioformat.cpp"
	"$OUT/format-test" "$HERE/devices" $([ "$1" = long ] && echo 1000000 || echo 30000)
fi

StackFlags=(-DDEVICES="\"$HERE/devices/\"")
stack "$HERE/audio-test.cpp" "$SRC"/audio/{usbsound,usbaudioformat}.cpp "$SRC/core/secondoutput.cpp"
"$OUT/stack-test" "$@"
