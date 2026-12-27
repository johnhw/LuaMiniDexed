#!/bin/bash
#
# A USB MIDI keyboard (Circle's USB host and MIDI drivers, our circle-usb-*
# patches, midikeyboard.cpp): QEMU with tests/usbmididev.py as the keyboard.
# Its notes arrive; after a transfer error, a STALL, or its plug knocked, the
# next notes do; one pulled out lets go of the notes it held; it can be
# plugged in and out 30 times; it is found though a request of its set-up
# fails; and MIDI sent to it when it refuses it, or
# never answers, holds nothing up for good.
# (QEMU's USB controller is the Pi 3's: a Pi 4's and 5's, the xHCI one, has a
# driver of its own, which nothing here runs.)
#
# Usage: tests/run-usbmidi.sh   (after qemu/build.sh; CASES="in cycles setup out" for some)
#
. "$(dirname "$0")/lib.sh"

STATUS=0
SOCK=$(mktemp -u "${TMPDIR:-/tmp}/usbmidi.XXXXXX")
DEV=
trap '[ -n "$DEV" ] && kill $DEV 2>/dev/null; rm -f "$SOCK"' EXIT

# usbmidi NAME LIMIT STEP...: a run of $OUT/usbmidi-NAME.cmd with the keyboard
# doing the steps (LOG in them: the run's log)
# (1 if NAME is not one of CASES)
usbmidi() {
	local name=$1 limit=$2
	shift 2
	case " ${CASES:-in cycles setup out} " in *" $name "*) ;; *) return 1 ;; esac
	LOG=$OUT/usbmidi-$name.log
	rm -f "$SOCK" "$LOG"
	python3 -u "$TESTS/usbmididev.py" "$SOCK" "${@/#LOG/$LOG}" > "$OUT/usbmidi-$name.dev" 2>&1 &
	DEV=$!
	for _ in $(seq 50); do [ -S "$SOCK" ] && break; sleep 0.1; done
	RUN_OPTS="-k $SOCK" "$TESTS/run-qemu.sh" -t "$limit" "$OUT/usbmidi-$name.cmd" >/dev/null || STATUS=1
	kill $DEV 2>/dev/null
	DEV=
	# the notes, as TG1 got them: + down, - up
	NOTES=$(sed -n 's/\r$//; s/^.* trace: synth keydown tg=1 note=\([0-9]*\) .*/+\1/p; s/^.* trace: synth keyup tg=1 note=\([0-9]*\)$/-\1/p' "$LOG" | tr '\n' ' ')
}

# same LABEL GOT WANTED
same() {
	if [ "$2" = "$3" ]; then
		echo "usbmidi: $1: as expected"
	else
		echo "usbmidi: $1: FAILED"
		echo "  got    $2"
		echo "  wanted $3"
		STATUS=1
	fi
}

card
# (LAST: the last note on, from 1 on what a step of the keyboard's is told by)
HOOK='lua require("hooks").on("midi.note_on", function(ch, note) _G.LAST = note end)'
FOUND='wait until 60000 require("native").md_device_present("umidi1") == 1'
READY="until LOG USBMIDI-READY"
# plugged in, its notes heard from now on
PLUGGED="until LOG umidi1:_ready"

cat > "$OUT/usbmidi-in.cmd" <<END1
trace synth on
$HOOK
$FOUND
echo USBMIDI-READY
wait until 250000 _G.LAST == 127
wait 500
quit 0
END1
# shellcheck disable=SC2086
usbmidi in 200 $READY \
	midi 09903C64 midi 08803C00 \
	error ioerror wait 1000 midi 09903D64 midi 08803D00 \
	error stall wait 1000 midi 09903E64 midi 08803E00 \
	midi 09903F64 wait 300 unplug wait 1500 plug $PLUGGED \
	midi 09904064 midi 08804000 \
	midi 09904164 wait 300 replug $PLUGGED midi 09904264 midi 08804200 \
	midi 09907F01 &&
same "notes, after errors and unplugged" "$NOTES" \
	"+60 -60 +61 -61 +62 -62 +63 -63 +64 -64 +65 -65 +66 -66 +127 "

# In and out, a note held each time
STEPS=()
WANTED=
for n in $(seq 30); do
	STEPS+=(midi "$(printf '099%x%02x64' 0 $((n + 30)))" wait 100 unplug wait 300 plug until LOG umidi1:_ready)
	WANTED="$WANTED+$((n + 30)) -$((n + 30)) "
done
cp "$OUT/usbmidi-in.cmd" "$OUT/usbmidi-cycles.cmd"
# shellcheck disable=SC2086
usbmidi cycles 300 $READY "${STEPS[@]}" midi 09907F01 &&
same "30 times in and out" "$NOTES" "$WANTED+127 "

# Each request of its set-up fails once, in turn: it is there all the same
STEPS=()
WANTED=
for n in $(seq 9); do
	STEPS+=(unplug wait 300 setup "$n" ioerror plug until LOG umidi1:_ready midi "$(printf '0990%02x64' $((n + 30)))" midi "$(printf '0880%02x00' $((n + 30)))")
	WANTED="$WANTED+$((n + 30)) -$((n + 30)) "
done
cp "$OUT/usbmidi-in.cmd" "$OUT/usbmidi-setup.cmd"
# shellcheck disable=SC2086
usbmidi setup 300 $READY "${STEPS[@]}" midi 09907F01 && {
	same "a request of its set-up fails, each in turn" "$NOTES" "$WANTED+127 "
	same "... and did fail" "$(grep -c "^control request .* fails" "$OUT/usbmidi-setup.dev")" 9
}

# MIDI to it: taken, refused, taken, never answered (the first such send costs
# 3 s, the next nothing), and after it is plugged in again taken once more
cat > "$OUT/usbmidi-out.cmd" <<END1
trace synth on
$HOOK
lua _G.send = function(n) require("midi").send("umidi1", string.char(0x90, n, 100), 3) end
$FOUND
echo USBMIDI-READY
wait until 30000 _G.LAST == 1
lua send(60)
wait 1000
echo USBMIDI-REFUSE
wait until 30000 _G.LAST == 2
lua send(61)
wait 1000
echo USBMIDI-TAKE
wait until 30000 _G.LAST == 3
lua send(62)
wait 1000
echo USBMIDI-HANG
wait until 30000 _G.LAST == 4
lua send(63)
lua send(64)
wait 5000
echo USBMIDI-ALIVE
wait until 30000 _G.LAST == 5
lua send(65)
wait 1000
quit 0
END1
# shellcheck disable=SC2086
usbmidi out 200 $READY midi 09900101 until LOG USBMIDI-REFUSE out stall midi 09900201 \
	until LOG USBMIDI-TAKE out ok midi 09900301 until LOG USBMIDI-HANG out hang midi 09900401 \
	until LOG USBMIDI-ALIVE unplug wait 1000 out ok plug $PLUGGED midi 09900501 && {
	same "MIDI out" "$(sed -n 's/^out 099\(.*\)64$/\1/p' "$OUT/usbmidi-out.dev" | tr '\n' ' ')" "03c 03d 03e 03f 041 "
	check "MIDI out: a device that hangs is left alone" "$LOG" "umidi1: takes no messages, none sent"
}
exit $STATUS
