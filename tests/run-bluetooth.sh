#!/bin/bash
# Suite: none
#
# MIDI over Bluetooth LE (bluetooth.midi; notes/ble.md), the whole kernel with a made-up chip and phone at the end of its
# mini UART (tests/fakebluetooth.py). Builds the QEMU kernel with BLE=1, and at the end the usual one again. The chip gets
# its firmware; the phone plays, is sent a SysEx, and goes with a note held; the setting off: not a byte to the chip; a chip
# that is deaf, one that sends nonsense, no enable_uart=1, no firmware: each a problem, said once, and the synth plays on.
# (Off in each mode of the boot, and in a safe one: the host tests bootmodes and safeboot.)
#
# Usage: tests/run-bluetooth.sh     (after BLE=1 tools/submod.sh. In the full tranche, not in run-all.sh)
#
. "$(dirname "$0")/lib.sh"
[ -e "$REPO/src/ble/upstream/.git" ] || { echo "bluetooth: NimBLE is not here (BLE=1 tools/submod.sh)" >&2; exit 1; }
STATUS=0
SOCK=$(mktemp -u "${TMPDIR:-/tmp}/bluetooth.XXXXXX")
CHIP=
trap '[ -n "$CHIP" ] && kill $CHIP 2>/dev/null; rm -f "$SOCK"
	echo "bluetooth: the usual kernel is built again: some minutes, and nothing else in this clone until then"
	"$REPO/qemu/build.sh" > "$OUT/bluetooth-build.log" 2>&1 && echo "bluetooth: src/kernel8.img is the usual one again" ||
		echo "bluetooth: the usual kernel was not built again (qemu/build.sh)"' EXIT
echo "bluetooth: the kernel with BLE=1 is built: some minutes"
BLE=1 "$REPO/qemu/build.sh" > "$OUT/bluetooth-build.log" 2>&1 ||
	{ echo "bluetooth: the kernel does not build:"; grep -m 10 "error" "$OUT/bluetooth-build.log"; exit 1; }

card
python3 "$TESTS/fakebluetooth.py" firmware "$OUT/BCM4345C0.hcd" || exit 1
printf 'enable_uart=1\n' > "$OUT/config-uart.txt"
mmd -i "$OUT/sd.img" ::/firmware 2>/dev/null
on_card() { mcopy -o -i "$OUT/sd.img" "$OUT/config-uart.txt" ::/config.txt && mcopy -o -i "$OUT/sd.img" "$OUT/BCM4345C0.hcd" ::/firmware/BCM4345C0.hcd; }
on_card || exit 1

# trial NAME DOES SETTING LIMIT < commands: a run with the chip doing that, and the setting
trial() {
	local name=bluetooth-$1
	rm -f "$SOCK"
	cat > "$OUT/$name.cmd"
	timeout -k 5 200 python3 -u "$TESTS/fakebluetooth.py" "$SOCK" "$2" > "$OUT/$name.chip" 2>&1 &
	CHIP=$!
	RUN_OPTS="-b $SOCK" with_settings "$name" "$OUT/$name.cmd" -t "$4" <<< "bluetooth.midi = $3" || STATUS=1
	wait $CHIP
	CHIPSTATUS=$?
	CHIP=
	LOG=$OUT/$name.log
}
PROBLEM='lua local f = require "fault" for _, p in ipairs(f.problems) do print("PROBLEM", p.where, p.text) end'
PLAYS='lua local s = require "synth" s.note_on(1, 60, 100) print("PLAYS", (s.voice_count(1)))'

trial play play true 170 <<EOF
wait until 9000 require("main").settled
lua local h = require "hooks" N, H = 0, {} h.on("midi.in", function(d, p) if d ~= "ble" then return end local on = p[0] == 0x90 and p[2] > 0 if on then N = N + 1 end H[p[1]] = on or nil end)
wait until 60000 require("bluetooth").state() == "connected"
wait until 9000 N >= 100
lua local t = {} for i = 0, 599 do t[#t + 1] = string.char(i % 128) end print("SENT", require("midi").send("ble", "\240" .. table.concat(t) .. "\247"))
wait until 9000 require("bluetooth").state() == "advertising"
wait 500
lua print("NOTES", N, "HELD", next(H))
bluetooth
wait 500
bluetooth off
wait until 9000 require("bluetooth").state() == "stopped"
wait 1500
$PLAYS
$PROBLEM
quit 0
EOF
[ $CHIPSTATUS = 0 ] || STATUS=1
check "its firmware, whole" "$OUT/bluetooth-play.chip" "^firmware: 64257 bytes, whole"
check "a phone found the service and played" "$OUT/bluetooth-play.chip" "^played"
check "a SysEx to the phone" "$OUT/bluetooth-play.chip" "^from the Pi: 602 bytes, in order"
check "to be found again once it has gone" "$OUT/bluetooth-play.chip" "^advertises again"
check "silent when told" "$OUT/bluetooth-play.chip" "^silent after bluetooth off"
check "every note, through the hooks, none left held" "$LOG" "NOTES	101	HELD	nil"
check "no byte lost" "$LOG" "bytes lost 0 times"
grep -a "PROBLEM" "$LOG" | grep bluetooth && { echo "bluetooth: a problem where there is none: FAILED"; STATUS=1; }
check "the synth plays" "$LOG" "PLAYS	1"

trial off listen false 60 <<EOF
wait until 9000 require("main").settled
wait 9000
lua print("STATE", require("bluetooth").state())
quit 0
EOF
check "off: not a byte" "$OUT/bluetooth-off.chip" "^bytes sent to the chip: 0"
check "off: off" "$LOG" "STATE	off"

trial deaf deaf true 60 <<EOF
wait until 9000 require("main").settled
wait until 15000 require("bluetooth").state() == "stopped"
wait 3000
$PROBLEM
$PLAYS
quit 0
EOF
check "a deaf chip: said" "$LOG" "PROBLEM	bluetooth	the chip does not answer"
check "a deaf chip: the synth plays" "$LOG" "PLAYS	1"

trial noise noise true 90 <<EOF
wait until 9000 require("main").settled
wait until 40000 require("bluetooth").state() == "stopped"
wait 3000
$PROBLEM
$PLAYS
quit 0
EOF
check "nonsense from the chip: said" "$LOG" "PROBLEM	bluetooth	what the chip sends makes no sense"
check "nonsense from the chip: the synth plays" "$LOG" "PLAYS	1"

mdel -i "$OUT/sd.img" ::/firmware/BCM4345C0.hcd
trial nofile play true 60 <<EOF
wait until 9000 require("main").settled
wait until 15000 require("bluetooth").state() == "stopped"
wait 500
$PROBLEM
quit 0
EOF
check "no firmware: said" "$LOG" "PROBLEM	bluetooth	no SD:/firmware/BCM4345C0.hcd on the card"

printf 'gpu_mem=16\n' > "$OUT/config-none.txt"
mcopy -o -i "$OUT/sd.img" "$OUT/config-none.txt" ::/config.txt
trial nouart listen true 60 <<EOF
wait until 9000 require("main").settled
wait 9000
$PROBLEM
quit 0
EOF
check "no enable_uart: said" "$LOG" "PROBLEM	bluetooth	enable_uart=1 is missing in config.txt"
check "no enable_uart: not a byte" "$OUT/bluetooth-nouart.chip" "^bytes sent to the chip: 0"
card
exit $STATUS
