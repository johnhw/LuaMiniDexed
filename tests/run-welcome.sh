#!/bin/bash
#
# The welcome at boot (display.welcome, menu.welcome): the test card has none
# (qemu/make-sd.sh), so this boots once with the default's text, checks that
# the display shows it over the menus' first screen and that the first PC
# key ends it, playing nothing (tests/cmd/welcome.cmd). The rest of the welcome is tested by
# "test welcome" (tests/lua/welcome.lua).
#
# Usage: tests/run-welcome.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out

STATUS=0
"$REPO/qemu/make-sd.sh" 'display.welcome="LuaMiniDexed"' >/dev/null
# (no performance banks: the test card's bad ones are problems, whose
# message at boot ends the welcome: menu.show_problems)
export MTOOLS_SKIP_CHECK=1
mdeltree -i "$OUT/sd.img" ::/performance && mmd -i "$OUT/sd.img" ::/performance
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/welcome.cmd" >/dev/null || STATUS=1
got=$(sed -n 's/^.*lua: welcome-check //p' "$OUT/welcome.log" | tr -d '\r')
want="boot: LuaMiniDexed over MiniDexed||Tone
after a key: none, notes 0"
if [ "$got" == "$want" ]; then
	echo "welcome: PASS"
else
	echo "welcome: FAILED: got" >&2
	echo "$got" >&2
	STATUS=1
fi
"$REPO/qemu/make-sd.sh" >/dev/null	# back to the default settings
exit $STATUS
