#!/bin/bash
#
# qemu/run.sh's stand-in for real hardware (notes/testing.md): runs a console
# command file on the Pi over the serial console (tools/hwconsole.py run:
# reboot, wait for Lua, send the file, log until "quit"), so that
# tests/run-qemu.sh runs a test on the Pi with
#
#   RUNNER=tests/hw/run.sh tests/run-qemu.sh -t 120 FILE [EXPECTED]
#
# With ONE_BOOT=1 the Pi is not restarted: Lua is (the console's "reset"), and "quit" is left out. A second in place
# of 30, but what C++ and the drivers hold is as the test before left it (the traces: off).
#
# Takes qemu/run.sh's options: -t and -i are used; -a cannot be (the
# Pi's kernel command line is cmdline.txt on its card) and stops the run;
# the others (-l -g -d -m -L -n) are ignored. The Pi's card must hold what
# the test reads (tools/make-hw-sd.sh, tools/deploy.py).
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
# (a Pi on a weak supply says so when it dips: in the middle of a test that counts the problems. Not here)
T=$(mktemp)
trap 'rm -f "$T"' EXIT
sed '/^wait until /a lua local g = require "cpuguard" local f = g.sense g.sense = function() local s = f() s.low_power = nil return s end' "$INPUT" > "$T"
INPUT=$T
if [ -n "$ONE_BOOT" ]; then
	mapfile -t lines < <(grep -v "^quit" "$INPUT")
	python3 "$HERE/../../tools/hwconsole.py" send -t "$TIMEOUT" -u "lua: one boot: done" \
		'lua os.remove(require("asleft").File)' reset "trace all off" "${lines[@]}" "echo one boot: done" &&
		echo "lua: > quit (not: one boot for all)"	# (what tests/run-qemu.sh looks for)
	exit
fi
python3 "$HERE/../../tools/hwconsole.py" run -t "$TIMEOUT" "$INPUT"
