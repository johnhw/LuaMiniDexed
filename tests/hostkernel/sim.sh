#!/bin/bash
#
# A Pi to use with no Pi: the host kernel booting a card as the release's, on the release's hardware as
# panel.cpp has it (two knobs, a 16x2 LCD drawn here when it changes, an OLED if a board has one, notes from
# the keyboard), and on this computer's network as hostnet.cpp has it: telnet on port 10023, FTP on 10021
# (admin, admin), mDNS, UDP and RTP MIDI and OSC as set. This terminal, or a pipe, is its serial console; Ctrl-T
# goes to the panel's keys and back. It reboots, and comes back. The clock keeps the wall's. No sound but to a
# file, no USB but a game pad (the console's "pad on", "pad up up a": usbpad.cpp): a Pi's speed is not shown either.
#
# Usage: tests/hostkernel/sim.sh [-n] [-c CARD.img] [-b BOARD] [-w FILE.wav] [-l] [run.sh's options]
#   -n        a new card (else the last one, with what was saved on it)
#   -c IMG    boot a copy of this card instead: docker/mdx card's, or a release's image
#   -b BOARD  the card's board, hwconfig/BOARD.lua (default luaminidexed, the release's). none: none, and no
#             panel, as QEMU's card and the test Pi (tests/hw/run-hw.sh --sim)
#   -w FILE   the sound, to this WAV file
#   -l        on the network (HOST_NET=lan), as a Pi is: else on 127.0.0.1 only, as the console has no password
#   run.sh's options follow: -a trace=4 (the display's writes, as text), -L 4 (more of the log)
#   SIM_DIR   (environment) where the card is kept (default tests/hostkernel/out/sim)
#   SYNTH_CORE (environment) the synth cores, as a build takes them
#   HOSTCHECK=san (environment) with the sanitizers (run.sh)
#   HOST_LCD, HOST_I2C, HOST_KNOBS (environment) another board's display and knobs (panel.cpp)
#   HOST_MIDI=PORT (environment) the serial MIDI's other end, both ways, on UDP ports PORT and PORT + 1 of 127.0.0.1
#             (panel.cpp): default HOST_PORTS + 1, 10001. tools/lua-sysex.py get --port udp:127.0.0.1:10001:10002
#   HOST_PAD=1 (environment) a game pad plugged in from the start (usbpad.cpp)
#
# To drive it from a script or an agent: a pipe, with \x14 (Ctrl-T) before panel keys and after them, e.g.
#   { sleep 3; printf '\x14\e[C\n\x14'; echo synths; sleep 2; echo quit; } | tests/hostkernel/sim.sh
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
DIR=${SIM_DIR:-$HERE/out/sim}
NEW= CARD= BOARD=luaminidexed WAV= NET=local
Recipe=4	# (what the card is made of, below: a card of another is made again)
while getopts "nc:b:w:l" o; do
	case $o in
	n) NEW=1 ;;
	c) CARD=$(realpath "$OPTARG") ;;
	b) BOARD=$OPTARG ;;
	w) WAV=$(realpath -m "$OPTARG") ;;
	l) NET=lan ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND - 1))
[ "${1:-}" = -- ] && shift
mkdir -p "$DIR"
export MTOOLS_SKIP_CHECK=1

echo "sim: the host kernel (the first time: half a minute)" >&2
make -s -C "$REPO/src" -f ../tests/hostkernel/Makefile -j"${JOBS:-$(nproc)}" $([ "${HOSTCHECK:-}" = san ] && echo SAN=1) > "$DIR/build.log" 2>&1 ||
	{ tail -20 "$DIR/build.log" >&2; exit 1; }

if [ -n "$CARD" ]; then
	[ -f "$CARD" ] || { echo "sim: no card $CARD" >&2; exit 1; }
	cp --sparse=always "$CARD" "$DIR/sd.img"	# (the kernel writes to its card: not to yours)
elif [ -n "$NEW" ] || [ ! -f "$DIR/sd.img" ] || [ "$(cat "$DIR/board" 2>/dev/null)" != "$BOARD $Recipe" ]; then
	echo "sim: a card as the release's, board $BOARD" >&2
	[ "$BOARD" = none ] || [ -f "$REPO/hwconfig/$BOARD.lua" ] || { echo "sim: no hwconfig/$BOARD.lua" >&2; exit 1; }
	# (not the boot files, the firmware or Wi-Fi's: the host kernel has no use for them)
	rm -rf "$DIR/stage"
	"$REPO/tools/stage-card.sh" $([ "$BOARD" = none ] || echo "-b $BOARD") -p settings,tools,boards,library,performances "$REPO" "$DIR/stage" \
		> "$DIR/card.log" 2>&1 || { tail -20 "$DIR/card.log" >&2; exit 1; }
	# (Ethernet, not Wi-Fi: hostnet.cpp is from the sockets down. FTP and the console, off in a release, on: the
	# simulated Pi is on 127.0.0.1 only, unless -l)
	printf '\n-- (tests/hostkernel/sim.sh)\nnetwork.enabled = true\nnetwork.type = "ethernet"\nnetwork.ftp = true\nnetwork.telnet = true\n' >> "$DIR/stage/minidexed.lua"
	MT=$("$REPO/tools/make-image.sh" "$DIR/sd.img" 256M)
	mcopy -s -i "$MT" "$DIR/stage"/* ::/ >> "$DIR/card.log" 2>&1
	echo "$BOARD $Recipe" > "$DIR/board"
fi

echo "sim: type console commands (help; synths; menu; pad on). Ctrl-T: the panel's keys. quit, or Ctrl-C, ends it" >&2
P=${HOST_PORTS:-10000}
echo "sim: telnet 127.0.0.1 $((P + 23)); FTP on $((P + 21)) (admin, admin)$([ $NET = lan ] && echo ", from this computer's address")" >&2
[ "$BOARD" = none ] || export HOST_PANEL=1 HOST_MIDI="${HOST_MIDI-$((P + 1))}"
export HOST_WAV=$WAV QOUT=$DIR HOST_NET=$NET HOST_REBOOT=1 HOST_RANDOM=1
exec "$HERE/run.sh" -I "$@"
