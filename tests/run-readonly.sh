#!/bin/bash
#
# The boot's modes (boot.mode, src/support/bootmode.h), through reboots and
# power cuts:
#   - asked for with "reboot readonly", for one boot: every way of writing to the
#     card refused, the card's image the same byte for byte after it, a
#     crash's reason kept without it;
#   - set to readonly: the one reboot that sees if the RAM is kept, then
#     nothing written from power on; each way back opens it for one boot (the
#     console, the SysEx, the menu, the reset button held on);
#   - boot.sdram: a file written in RAM, lost at a reset, or synced; a card changed meanwhile;
#   - iron: the card's files in RAM, and written there; FTP and the rest off, a USB drive written, a USB device
#     unplugged;
#   - lockdown: MIDI in (USB, with usbmididev.py, and serial) without SysEx, the
#     display and the buttons; no network, screen, scripts, card modules, other
#     USB devices; out by the SysEx;
#   - headless-lockdown: notes played, and nothing else answers; out by the SysEx;
#   - a mode asked for for a minute: it ends by itself;
#   - the black box (support/blackbox.h): what a reset leaves of the boot before, on the card after it;
#   - a Pi whose RAM is lost in a reset: never locked, and a problem says so.
#
# Usage: tests/run-readonly.sh [PART...]   (after qemu/build.sh; the parts:
#        the functions at the end of readonly.py)
#
. "$(dirname "$0")/lib.sh"
card
python3 "$TESTS/readonly.py" "$OUT" "$@" || STATUS=1
card	# (a fresh boot record for the tests after)
exit ${STATUS:-0}
