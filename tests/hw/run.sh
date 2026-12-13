#!/bin/bash
#
# qemu/run.sh's stand-in for real hardware (notes/debug_plan.md): runs a console
# command file on the Pi over the serial console (tools/hwconsole.py run:
# reboot, wait for Lua, send the file, log until "quit"), so that
# tests/run-qemu.sh runs a test on the Pi with
#
#   RUNNER=tests/hw/run.sh tests/run-qemu.sh -t 120 FILE [EXPECTED]
#
# Takes qemu/run.sh's options: -t and -i are used; -a cannot be (the
# Pi's kernel command line is cmdline.txt on its card) and stops the run;
# the others (-l -g -d -m -L -n) are ignored. The Pi's card must hold what
# the test reads (notes/make-hw-sd.sh, tools/deploy.py).
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
TIMEOUT=60
INPUT=""
while getopts "t:l:gdm:L:i:a:n:" opt; do
	case $opt in
	t) TIMEOUT=$OPTARG ;;
	i) INPUT=$OPTARG ;;
	a) echo "tests/hw/run.sh: -a $OPTARG: put it in the Pi's cmdline.txt" >&2; exit 1 ;;
	*) ;;
	esac
done
[ -n "$INPUT" ] || { echo "tests/hw/run.sh: needs -i FILE" >&2; exit 1; }
exec python3 "$HERE/../../tools/hwconsole.py" run -t "$TIMEOUT" "$INPUT"
