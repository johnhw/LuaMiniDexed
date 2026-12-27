#!/bin/bash
#
# Runs a command when one of a few places is free: builds and QEMU runs of several agents on one
# computer, which else all fail their timing tests together (notes/bug-hunt.md, 4. Fix).
#
# Usage: [SLOTS=3] tools/slot.sh COMMAND...     (the places are the computer's, not the clone's)
#
D=${XDG_RUNTIME_DIR:-/tmp}/minidexed-slots
mkdir -p "$D"
while :; do
	for ((i = 1; i <= ${SLOTS:-3}; i++)); do
		exec 9> "$D/$i"
		if flock -n 9; then
			"$@" 9>&-		# (nothing it leaves behind keeps the place)
			exit $?
		fi
	done
	sleep 2
done
