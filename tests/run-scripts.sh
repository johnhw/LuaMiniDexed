#!/bin/bash
#
# User scripts test (Step 5): uploads examples/scripts/transpose.lua over
# MIDI SysEx (made by tools/lua-sysex.py) and stores it on the SD card,
# plays notes through it, changes the transposition with its menu item and
# unloads it again over SysEx. A second boot of the same SD card image must
# load the stored script by itself; the test then deletes it.
#
# The synth, midi (the answers to the SysEx) and lcd trace lines are
# compared with tests/expected/scripts-N.gz.
#
# Usage: tests/run-scripts.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"

# The SysEx files go on the SD card (SD:/test/), for the console command
# "sysex": console lines as long as these messages stall QEMU's serial
# input
SCRIPT=$REPO/examples/scripts/transpose.lua
SYSEX="python3 $REPO/tools/lua-sysex.py"
$SYSEX load "$SCRIPT" --store -o "$OUT/store.syx"
$SYSEX load "$SCRIPT" -o "$OUT/load.syx"
$SYSEX unload transpose -o "$OUT/unload.syx"
load() { echo "sysex ${1:-load}.syx"; }
unload() { echo "sysex unload.syx"; }
notes() { printf "midi 90 3c 64\nmidi 80 3c 00\n"; }

{
	echo "trace synth on"
	echo "trace midi on"
	echo "echo -- no script"
	notes
	echo "echo -- upload and store"
	load store
	notes
	echo "echo -- the menu item: Transpose +2"
	echo "trace lcd on"
	echo "menu StepDown"
	echo "menu Select"
	echo "menu StepUp 2"
	echo "trace lcd off"
	notes
	echo "echo -- a note held while the script is replaced, then released"
	echo "midi 90 40 64"
	load
	echo "midi 80 40 00"
	echo "hooks"
	echo "script"
	echo "echo -- unload"
	unload
	notes
	echo "echo -- unload again: not loaded"
	unload
	echo "quit 0"
} > "$OUT/scripts-1.cmd"

{
	echo "trace synth on"
	echo "trace midi on"
	echo "echo -- loaded at boot"
	echo "script"
	notes
	echo "echo -- delete"
	echo "script delete transpose"
	echo "script"
	notes
	echo "quit 0"
} > "$OUT/scripts-2.cmd"

STATUS=0
"$REPO/qemu/make-sd.sh" >/dev/null
MTOOLS_SKIP_CHECK=1 mcopy -i "$OUT/sd.img" "$OUT/store.syx" "$OUT/load.syx" "$OUT/unload.syx" ::/test/
for n in 1 2; do
	"$TESTS/run-qemu.sh" -t 60 "$OUT/scripts-$n.cmd" || STATUS=1
	grep "^synth \|^midi send\|^lcd " "$OUT/scripts-$n.trace" > "$OUT/scripts-$n"
	expect "scripts-$n" "$OUT/scripts-$n" "scripts $n: synth, midi send and lcd lines" || STATUS=1
	grep -h "lua: scripts\|lua: hook" "$OUT/scripts-$n.log" | sed 's/^[0-9:.]* //'
done
"$REPO/qemu/make-sd.sh" >/dev/null	# a clean SD card again
exit $STATUS
