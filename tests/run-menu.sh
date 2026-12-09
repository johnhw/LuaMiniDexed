#!/bin/bash
#
# Phase F and G equivalence test: runs the menu cases (menu-body.cmd, written
# by tests/gen-menu-tests.py into the SD image by qemu/make-sd.sh) with the
# C++ menus (menu-cpp.cmd) and with Lua's (menu-lua.cmd, which also format
# the display in Lua), with performances loaded on selection and on Select
# (PerformanceSelectToLoad). The display writes (lcd), the bytes sent to the
# display device (display), and the menu and synth trace lines must be the
# same. Each run gets a new SD image,
# as the cases save and delete performances.
#
# Usage: tests/run-menu.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

# GPIO buttons off: QEMU reads every GPIO pin as 0 (pressed)
NOGPIO="ButtonPinBack=0 ButtonPinSelect=0 ButtonPinHome=0 ButtonPinShortcut=0"

STATUS=0
for settings in "" "PerformanceSelectToLoad=1"; do
	echo "== settings: ${settings:-default}"
	for t in menu-cpp menu-lua; do
		# shellcheck disable=SC2086
		"$REPO/qemu/make-sd.sh" $NOGPIO $settings >/dev/null
		"$TESTS/run-qemu.sh" -t 300 "$TESTS/cmd/$t.cmd" || STATUS=1
	done

	for cat in lcd display menu synth; do
		a=$(grep "^$cat " "$OUT/menu-cpp.trace")
		b=$(grep "^$cat " "$OUT/menu-lua.trace")
		if [ -z "$a" ]; then
			echo "menu: no $cat lines" >&2
			STATUS=1
		elif [ "$a" == "$b" ]; then
			echo "menu: $cat lines match ($(grep -c "^$cat " "$OUT/menu-lua.trace") lines)"
		else
			echo "menu: $cat lines DIFFER" >&2
			diff <(echo "$a") <(echo "$b") | head -30 >&2
			STATUS=1
		fi
	done
	if ! diff -q "$OUT/menu-cpp.trace" "$OUT/menu-lua.trace" >/dev/null; then
		echo "menu: (the lines interleave differently)"
	fi
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
