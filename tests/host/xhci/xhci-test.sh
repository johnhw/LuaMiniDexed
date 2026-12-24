#!/bin/bash
#
# Host test of the xHCI driver's part of circle-usb-xerrors.diff (USB on a Pi 4
# and 5, which QEMU does not have; notes/upstream_patches.md): Circle's
# endpoint, ring and command code against a controller made up from the xHCI
# specification (xhci-test.cpp). After an error, a transfer or a command that
# hangs, the next ones work, with the right data toggle, nothing left behind.
# Needs g++ and Circle's git history.
#
# Usage: tests/host/xhci/xhci-test.sh
#
. "$(dirname "$0")/../lib.sh"
need_circle

git -C "$CIRCLE" archive HEAD include lib/usb | tar x -C "$OUT"
git -C "$OUT" init -q
for p in "$REPO"/src/patches/circle-usb-*.diff; do
	git -C "$OUT" apply --include='lib/usb/*' --include='include/circle/usb/*' "$p"
done
U=$OUT/lib/usb
g++ -g -O1 -std=c++17 -w -fpermissive -fsanitize=address,undefined -D__circle__ -DRASPPI=4 -DAARCH=64 -DUSE_XHCI_INTERNAL \
	-I"$HERE/inc" -I"$OUT/include" -o "$OUT/xhci-test" "$HERE/xhci-test.cpp" \
	"$U/xhciendpoint.cpp" "$U/xhciring.cpp" "$U/xhcicommandmanager.cpp" "$U/usbrequest.cpp"
"$OUT/xhci-test"
