#!/bin/bash
#
# The QEMU regression set (when to run what: notes/testing.md): the smoke
# and queue tests, the in-kernel tests (tests/lua/*.lua) and the suites.
# Their output is compared with the expected output in tests/expected/ (see
# tests/lib.sh; FREEZE=1 accepts the current output instead). Each run stops at its "quit" or, if it hangs, at its time limit (QEMU is
# killed). Exit status 0 if all pass. About 30 minutes.
#
# Usage: tests/run-all.sh [NAME...]   (after qemu/build.sh)
#   NAME  only these, in the order given: smoke, queue, an in-kernel test
#         (tests/lua/NAME.lua) or a suite (midi or run-midi: tests/run-midi.sh;
#         run-welcome and run-remote, as there are in-kernel tests of those names)
#
. "$(dirname "$0")/lib.sh"

if [ $# -gt 0 ]; then
	card
	for name in "$@"; do
		suite=${name#run-}
		if [ "$name" = smoke ] || [ "$name" = queue ] || [ -f "$TESTS/lua/$name.lua" ]; then
			check_run "$name"
		elif [ -f "$TESTS/run-$suite.sh" ] && [ "$suite" != all ] && [ "$suite" != qemu ]; then
			run "$suite" "$TESTS/run-$suite.sh"
			card	# (a suite may leave the card as it set it)
		else
			echo "run-all.sh: no test or suite $name" >&2
			FAILED+=("$name")
		fi
	done
	[ ${#FAILED[@]} -eq 0 ] && echo "PASSED: $*" && exit 0
	echo "FAILED: ${FAILED[*]}" >&2
	exit 1
fi

card
check_run smoke
check_run queue
# The in-kernel tests: each logs a hash of its results
for name in $(inkernel_names); do
	check_run "$name"
done

run midi "$TESTS/run-midi.sh"
run parse "$TESTS/run-parse.sh"
run ui "$TESTS/run-ui.sh"
run menu "$TESTS/run-menu.sh"
run welcome "$TESTS/run-welcome.sh"
run boot "$TESTS/run-boot.sh"
run net "$TESTS/run-net.sh"
run scripts "$TESTS/run-scripts.sh"
run fault "$TESTS/run-fault.sh"
run watchdog "$TESTS/run-watchdog.sh"
run screenfault "$TESTS/run-screenfault.sh"
run sdlua "$TESTS/run-sdlua.sh"
run gpio "$TESTS/run-gpio.sh"
run pinsafe "$TESTS/run-pinsafe.sh"
run debug "$TESTS/run-debug.sh"
run bootguard "$TESTS/run-bootguard.sh"
run readonly "$TESTS/run-readonly.sh"
run memory "$TESTS/run-memory.sh"
run usbdrive "$TESTS/run-usbdrive.sh"
run usbmidi "$TESTS/run-usbmidi.sh"
run remote "$TESTS/run-remote.sh"

if [ ${#FAILED[@]} -eq 0 ]; then
	echo "ALL PASSED"
else
	echo "FAILED: ${FAILED[*]}" >&2
	exit 1
fi
