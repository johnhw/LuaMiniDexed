#!/bin/bash
# Suite: host too
#
# The welcome at boot (display.welcome, menu.welcome): the test card has none
# (qemu/make-sd.sh), so this boots once with the default's text, checks that
# the display shows it over the menus' first screen and that the first PC
# key ends it, playing nothing (tests/cmd/welcome.cmd). The rest of the welcome is tested by
# "test welcome" (tests/lua/welcome.lua).
#
# Usage: tests/run-welcome.sh   (after qemu/build.sh)
#
. "$(dirname "$0")/lib.sh"

STATUS=0
card 'display.welcome="LuaMiniDexed"'
# (no performance banks: the test card's bad ones are problems, whose
# message at boot ends the welcome: menu.show_problems)
mdeltree -i "$OUT/sd.img" ::/sysex/voice	# (and its files with no number)
mdeltree -i "$OUT/sd.img" ::/performance && mmd -D s -i "$OUT/sd.img" ::/performance
"$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/welcome.cmd" >/dev/null || STATUS=1
got=$(sed -n 's/^.*lua: welcome-check //p' "$OUT/welcome.log" | tr -d '\r')
want="boot: LuaMiniDexed over MiniDexed||Performance
after a key: none, notes 0"
if [ "$got" == "$want" ]; then
	echo "welcome: PASS"
else
	echo "welcome: FAILED: got" >&2
	echo "$got" >&2
	STATUS=1
fi
card	# back to the default settings
exit $STATUS
