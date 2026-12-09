#!/bin/bash
#
# Phase F, G and H1 equivalence test: runs the menu cases (menu-body.cmd,
# written by tests/gen-menu-tests.py into the SD image by qemu/make-sd.sh)
# with the C++ menus (menu-cpp.cmd), with Lua's (menu-lua.cmd, which also
# format the display in Lua) and with Lua's owning the performances too
# (menu-perf.cmd) and with Lua running the synthesizer (menu-synth.cmd,
# its state checked against C++'s), with performances loaded on selection and on Select
# (PerformanceSelectToLoad). The display writes (lcd), the bytes sent to the
# display device (display), and the menu and synth trace lines must be the
# same, and so must the performance files on the SD card afterwards. Each run gets a new SD image,
# as the cases save and delete performances.
#
# Usage: tests/run-menu.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

# GPIO buttons off: QEMU reads every GPIO pin as 0 (pressed)
NOGPIO="ButtonPinBack=0 ButtonPinSelect=0 ButtonPinHome=0 ButtonPinShortcut=0"

# A *-synth or *-boot run compares synth.lua's state with C++'s after every
# change (synth verify on): its log must have no mismatch and a clean final
# check. A *-boot run starts with LuaSynth=1: C++ has no voice banks then,
# and Lua loads them and the start-up performance.
check_synth() {
	local log=$OUT/$1.log
	case $1 in *-synth|*-boot) ;; *) return 0 ;; esac
	if grep -q "synth MISMATCH" "$log" || ! grep -q "synth check: 0 mismatches" "$log"; then
		echo "$1: synth state DIFFERS from C++'s" >&2
		grep "synth MISMATCH\|synth check" "$log" | head -10 >&2
		return 1
	fi
	echo "$1: synth state matches C++'s after every change"
}

STATUS=0
for settings in "" "PerformanceSelectToLoad=1"; do
	echo "== settings: ${settings:-default}"
	for t in menu-cpp menu-lua menu-perf menu-synth menu-boot; do
		boot=
		if [ $t == menu-boot ]; then boot=LuaSynth=1; fi
		# shellcheck disable=SC2086
		"$REPO/qemu/make-sd.sh" $NOGPIO $settings $boot >/dev/null
		cmd=$TESTS/cmd/$t.cmd
		if [ $t == menu-boot ]; then	# the cases of menu-synth.cmd, under its own name
			cmd=$OUT/menu-boot.cmd
			cp "$TESTS/cmd/menu-synth.cmd" "$cmd"
		fi
		"$TESTS/run-qemu.sh" -t 300 "$cmd" || STATUS=1
		# the performance files as the run left them
		rm -rf "$OUT/$t-sd"
		mkdir -p "$OUT/$t-sd"
		mcopy -s -i "$OUT/sd.img" ::/performance ::/performance.ini "$OUT/$t-sd/"
	done

	for t in menu-lua menu-perf menu-synth menu-boot; do
		check_synth $t || STATUS=1
		for cat in lcd display menu synth; do
			a=$(grep "^$cat " "$OUT/menu-cpp.trace")
			b=$(grep "^$cat " "$OUT/$t.trace")
			if [ -z "$a" ]; then
				echo "$t: no $cat lines" >&2
				STATUS=1
			elif [ "$a" == "$b" ]; then
				echo "$t: $cat lines match ($(grep -c "^$cat " "$OUT/$t.trace") lines)"
			else
				echo "$t: $cat lines DIFFER" >&2
				diff <(echo "$a") <(echo "$b") | head -30 >&2
				STATUS=1
			fi
		done
		if ! diff -q "$OUT/menu-cpp.trace" "$OUT/$t.trace" >/dev/null; then
			echo "$t: (the lines interleave differently)"
		fi
		if diff -r "$OUT/menu-cpp-sd" "$OUT/$t-sd" >&2; then
			echo "$t: performance files match ($(find "$OUT/$t-sd" -type f | wc -l) files)"
		else
			echo "$t: performance files DIFFER" >&2
			STATUS=1
		fi
	done
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
