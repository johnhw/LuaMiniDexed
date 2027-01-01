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
#   -a OPTS      add OPTS to the kernel command line, e.g. "trace=64"
#   -n FWD       a USB network device on QEMU's user network (10.0.2.0/24,
#                gateway 10.0.2.2, no DHCP answer seen by Circle: set a
#                static 10.0.2.15), with host forwards FWD ("none" for none),
#                e.g. "hostfwd=tcp::2121-:21,hostfwd=udp::1999-:1999"
#   -u IMG       a USB drive (mass storage) of the raw image IMG (a FAT32 or
#                exFAT file system, no partition table needed): umsd1, USB:
#                (device_del usbstick on the monitor, -m, pulls it out). Given twice: a second one, usbstick2, USB2:
#   -b SOCK      the mini UART, which goes to a Pi's Bluetooth chip, on the unix
#                socket SOCK (tests/fakebluetooth.py, a made-up chip; a kernel of
#                BLE=1 qemu/build.sh)
#   -k SOCK      a USB device whose far end listens on the unix socket SOCK
#                (tests/usbmididev.py, a MIDI keyboard: start it first)
#
# Needs qemu-system-arm (provides qemu-system-aarch64), qemu/build.sh and
# qemu/make-sd.sh run first.
#
set -e

QDIR=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$QDIR/.." && pwd)
KERNEL=$REPO/src/kernel8.img
IMG=${QOUT:-$QDIR/out}/sd.img

TIMEOUT=""
INPUT=""
SERIAL="mon:stdio"
EXTRA=()
LOGLEVEL=4
APPEND=""

while getopts "t:l:gdm:L:i:a:n:u:k:b:" opt; do
	case $opt in
	t) TIMEOUT=$OPTARG ;;
	l) SERIAL="file:$OPTARG" ;;
	g) EXTRA+=(-s -S) ; echo "Waiting for GDB on :1234" >&2 ;;
	d) EXTRA+=(-d guest_errors,unimp -D "$QDIR/out/qemu-debug.log") ;;
	m) rm -f "$OPTARG"; EXTRA+=(-monitor "unix:$OPTARG,server,nowait") ;;
	L) LOGLEVEL=$OPTARG ;;
	i) INPUT=$OPTARG ;;
	a) APPEND="$APPEND $OPTARG" ;;
	n) FWD=",$OPTARG"; [ "$OPTARG" == none ] && FWD=""
	   EXTRA+=(-device usb-net,netdev=n0 -netdev "user,id=n0$FWD") ;;
	u) EXTRA+=(-device "usb-storage,id=usbstick$STICK,drive=usbdrive$STICK" -drive "if=none,id=usbdrive$STICK,file=$OPTARG,format=raw")
	   STICK=2 ;;
	b) EXTRA+=(-serial "unix:$OPTARG,server=on,wait=off") ;;	# (the second -serial)
	k) EXTRA+=(-chardev "socket,id=redir,path=$OPTARG" -device usb-redir,chardev=redir) ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 1 ;;
	esac
done
shift $((OPTIND-1))
[ "$1" == "--" ] && shift

[ -f "$KERNEL" ] || { echo "$KERNEL missing: run qemu/build.sh" >&2; exit 1; }
"$QDIR/fresh.sh" || true	# (only said)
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
	-append "logdev=ttyS1 loglevel=$LOGLEVEL exit=semihost$APPEND"
	"${EXTRA[@]}" "$@")

if [ -n "$INPUT" ]; then
	# The console reads the file as if typed. QEMU must not see the end of
	# the input (it would stop reading the serial port), so keep stdin open.
	# The first byte can be lost while the UART starts: begin with newlines.
	# The feeder is a process substitution, not a pipeline: bash would wait
	# for a pipeline's sleep even after QEMU has exited.
	exec 3< <(printf "\n\n"; cat "$INPUT"; exec sleep "${TIMEOUT:-infinity}")
	FEEDER=$!
	STATUS=0
	if [ -n "$TIMEOUT" ]; then
		# A wedged QEMU ignores SIGTERM: SIGKILL it 5 s later
		timeout -k 5 "$TIMEOUT" "${CMD[@]}" <&3 || STATUS=$?
	else
		"${CMD[@]}" <&3 || STATUS=$?
	fi
	kill "$FEEDER" 2>/dev/null || true
	exec 3<&-
	[ $STATUS -eq 0 ] || [ $STATUS -eq 124 ] || [ $STATUS -eq 137 ]
elif [ -n "$TIMEOUT" ]; then
	STATUS=0
	timeout -k 5 "$TIMEOUT" "${CMD[@]}" </dev/null || STATUS=$?
	[ $STATUS -eq 0 ] || [ $STATUS -eq 124 ] || [ $STATUS -eq 137 ]
else
	exec "${CMD[@]}"
fi
