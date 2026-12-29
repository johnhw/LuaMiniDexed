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
#   pad-test.cpp    of the same: each kind of game pad with its own reports, from
#                   documents, not from a pad.
# The first is a program of its own; what the second is made with is in stack.sh, scenes.h, world.cpp, devices.h.
# Needs g++ and Circle's git history.
#
# Usage: tests/host/xhci/xhci-test.sh [N]
#   N   only that run of plug-test's or pad-test's (its failures give the number), with its log
#
. "$(dirname "$0")/../lib.sh"
need_circle

. "$HERE/stack.sh"
circle_usb
U=$OUT/lib/usb
g++ -g -O1 -std=c++17 -w -fpermissive -fsanitize=address,undefined -D__circle__ -DRASPPI=4 -DAARCH=64 -DUSE_XHCI_INTERNAL \
	-I"$HERE/inc" -I"$OUT/include" -o "$OUT/xhci-test" "$HERE/xhci-test.cpp" \
	"$U/xhciendpoint.cpp" "$U/xhciring.cpp" "$U/xhcicommandmanager.cpp" "$U/usbrequest.cpp"
[ $# -gt 0 ] || "$OUT/xhci-test"

stack "$HERE/plug-test.cpp" "$HERE/pad-test.cpp"
"$OUT/stack-test" "$@"
