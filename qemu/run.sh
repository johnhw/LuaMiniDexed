#!/bin/bash
#
# Run MiniDexed headless in QEMU (raspi3b, 64-bit).
#
# The kernel log and stdout (printf/std::cout) go to the emulated PL011 UART
# (ttyS1), because "logdev=ttyS1" is passed on the kernel command line.
# Serial MIDI is disabled in this mode (it uses the same UART).
#
# Usage: qemu/run.sh [options] [-- extra qemu args]
#   -t SECS      stop QEMU after SECS seconds (default: run until Ctrl-A X)
#   -l FILE      write the serial log to FILE instead of the terminal
#   -g           start halted and wait for GDB on tcp::1234
#   -d           write QEMU guest errors/unimplemented-device accesses to
#                qemu/out/qemu-debug.log
#   -m SOCK      QEMU monitor on unix socket SOCK (for screendump, info registers)
#   -L LEVEL     Circle log level 0-5 (default 4 = debug)
#   -i FILE      send FILE to the serial console (console commands, see
#                src/lua/console.lua); implies plain stdio, not the monitor
#
# Needs qemu-system-arm (provides qemu-system-aarch64), qemu/build.sh and
# qemu/make-sd.sh run first.
#
set -e

QDIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$QDIR/.." && pwd)
KERNEL=$REPO/src/kernel8.img
IMG=$QDIR/out/sd.img

TIMEOUT=""
INPUT=""
SERIAL="mon:stdio"
EXTRA=()
LOGLEVEL=4

while getopts "t:l:gdm:L:i:" opt; do
	case $opt in
	t) TIMEOUT=$OPTARG ;;
	l) SERIAL="file:$OPTARG" ;;
	g) EXTRA+=(-s -S) ; echo "Waiting for GDB on :1234" >&2 ;;
	d) EXTRA+=(-d guest_errors,unimp -D "$QDIR/out/qemu-debug.log") ;;
	m) rm -f "$OPTARG"; EXTRA+=(-monitor "unix:$OPTARG,server,nowait") ;;
	L) LOGLEVEL=$OPTARG ;;
	i) INPUT=$OPTARG ;;
	*) sed -n '2,25p' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))
[ "$1" == "--" ] && shift

[ -f "$KERNEL" ] || { echo "$KERNEL missing: run qemu/build.sh" >&2; exit 1; }
[ -f "$IMG" ] || { echo "$IMG missing: run qemu/make-sd.sh" >&2; exit 1; }

# Interactive: serial multiplexed with the QEMU monitor on the terminal
# (Ctrl-A C toggles monitor, Ctrl-A X quits). With a timeout: plain stdio.
if { [ -n "$TIMEOUT" ] || [ -n "$INPUT" ]; } && [ "$SERIAL" == "mon:stdio" ]; then
	SERIAL="stdio"
fi

CMD=(qemu-system-aarch64 -M raspi3b
	-kernel "$KERNEL"
	-drive "file=$IMG,if=sd,format=raw"
	-serial "$SERIAL"
	-display none
	-semihosting
	-append "logdev=ttyS1 loglevel=$LOGLEVEL"
	"${EXTRA[@]}" "$@")

if [ -n "$INPUT" ]; then
	# The console reads the file as if typed. QEMU must not see the end of
	# the input (it would stop reading the serial port), so keep stdin open.
	# The first byte can be lost while the UART starts: begin with newlines.
	if [ -n "$TIMEOUT" ]; then
		{ printf "\n\n"; cat "$INPUT"; sleep "$TIMEOUT"; } | timeout "$TIMEOUT" "${CMD[@]}" || [ $? -eq 124 ]
	else
		{ printf "\n\n"; cat "$INPUT"; sleep infinity; } | "${CMD[@]}"
	fi
elif [ -n "$TIMEOUT" ]; then
	timeout "$TIMEOUT" "${CMD[@]}" </dev/null || [ $? -eq 124 ]
else
	exec "${CMD[@]}"
fi
