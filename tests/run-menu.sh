#!/bin/bash
#
# Menu test: runs the menu cases (menu-body.cmd, written by
# tests/gen-menu-tests.py into the SD image by qemu/make-sd.sh;
# tests/cmd/menu.cmd) with performances loaded on selection and on Select
# (PerformanceSelectToLoad). The display writes (lcd), the bytes sent to the
# display device (display), the menu and synth trace lines, and the
# performance files on the SD card afterwards (their MD5 sums) are compared
# with the expected ones (tests/expected/menu-SETTINGS-*.gz, frozen from the
# C++ menus and performances; see tests/expected.sh). Each run gets a new SD
# image, as the cases save and delete performances.
#
# Usage: tests/run-menu.sh   (after qemu/build.sh; FREEZE=1 to accept)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
export MTOOLS_SKIP_CHECK=1
. "$TESTS/expected.sh"

# GPIO buttons off: QEMU reads every GPIO pin as 0 (pressed)
NOGPIO="ButtonPinBack=0 ButtonPinSelect=0 ButtonPinHome=0 ButtonPinShortcut=0"

STATUS=0
for settings in "" "PerformanceSelectToLoad=1"; do
	s=${settings:+select}
	s=${s:-default}
	echo "== settings: $s"
	# shellcheck disable=SC2086
	"$REPO/qemu/make-sd.sh" $NOGPIO $settings $BOOT >/dev/null
	"$TESTS/run-qemu.sh" -t 300 "$TESTS/cmd/menu.cmd" || STATUS=1
	for cat in lcd display menu synth; do
		grep "^$cat " "$OUT/menu.trace" > "$OUT/menu-$s-$cat"
		expect "menu-$s-$cat" "$OUT/menu-$s-$cat" "menu $s: $cat lines" || STATUS=1
	done
	# the performance files as the run left them
	rm -rf "$OUT/menu-sd"
	mkdir -p "$OUT/menu-sd"
	mcopy -s -i "$OUT/sd.img" ::/performance ::/performance.ini "$OUT/menu-sd/"
	(cd "$OUT/menu-sd" && find . -type f -print0 | sort -z | xargs -0 md5sum) > "$OUT/menu-$s-files"
	expect "menu-$s-files" "$OUT/menu-$s-files" "menu $s: performance files" || STATUS=1
done
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
