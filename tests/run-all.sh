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
#        tests/run-all.sh --host [--san | --valgrind] [-j N] [NAME...]
#   On this computer, in the host kernel (tests/hostkernel; made first if it is not up to date), N at a
#   time (default: a job for each processor): the same tests, runner and expected output. With no NAME: smoke, queue, the in-kernel
#   tests and the suites that need nothing of QEMU's (HostSuites): about a minute.
#   --san: with the address and undefined-behaviour sanitizers. --valgrind: under valgrind, which also finds
#   memory read before it is written: slow, for a release.
#
. "$(dirname "$0")/lib.sh"

HostSuites="midi parse ui menu run-welcome scripts fault debug panel editor"
if [ "$1" = --host ]; then
	shift
	JOBS=${JOBS:-$(nproc)} MODE=
	while [ $# -gt 0 ]; do
		case $1 in
		-j) jobs_ok "${2:-}"; JOBS=$2; shift ;;
		--san) MODE=san ;;
		--valgrind) MODE=valgrind ;;
		-*) echo "run-all.sh: --host has no $1" >&2; exit 1 ;;
		*) break ;;
		esac
		shift
	done
	H=$TESTS/hostkernel
	RUNS=$H/out/runs
	mkdir -p "$H/out"
	# (one run at a time in a clone: a second's rm -rf took the first's cards from under it)
	exec 8> "$H/out/runs.lock"
	flock -n 8 || { echo "run-all.sh: another run-all.sh --host runs in this clone (its lock: $H/out/runs.lock): wait for it" >&2; exit 1; }
	rm -rf "$RUNS"; mkdir -p "$RUNS"
	make -s -C "$REPO/src" -f ../tests/hostkernel/Makefile -j"$JOBS" $([ "$MODE" = san ] && echo SAN=1) > "$H/out/build.log" 2>&1 ||
		{ grep -E "error|undefined" "$H/out/build.log" | head >&2; echo "run-all.sh: the host kernel does not build: $H/out/build.log" >&2; exit 1; }
	QOUT=$RUNS/card "$REPO/qemu/make-sd.sh" >/dev/null || exit 1
	export HOST_CARD=$RUNS/card RUNNER=$H/run.sh HOSTCHECK=$MODE RUNS
	# shellcheck disable=SC2086
	[ $# -gt 0 ] || set -- $HostSuites smoke queue $(inkernel_names)
	# (a folder and a card for each; what a run says is shown as it ends)
	printf '%s\n' "$@" | xargs -P "$JOBS" -I{} bash -c '
		"$0" "$1" > "$RUNS/$1.txt" 2>&1 && : || touch "$RUNS/$1.failed"
		cat "$RUNS/$1.txt"; rm -f "$RUNS/$1/sd.img"' "$TESTS/run-all.sh" {} 2>&1 | grep -v "^PASSED: "
	XARGS=${PIPESTATUS[1]}
	# (each that was asked for has ended, passed or failed: else none passed it. xargs' 123 is a test's failure)
	for name in "$@"; do [ -e "$RUNS/$name.txt" ] || touch "$RUNS/$name.failed"; done
	case $XARGS in 0|123) ;; *) echo "run-all.sh: xargs ended $XARGS" >&2; touch "$RUNS/xargs.failed" ;; esac
	# (what a sanitizer or valgrind says fails no test: said here, each place once)
	if [ -n "$MODE" ]; then
		grep -ahE -A6 "runtime error: |ERROR: AddressSanitizer|^==[0-9]+== [A-Z]" "$RUNS"/*/*.log | sed -E 's/^==[0-9]+== ?//; s/0x[0-9A-F]+: //' > "$RUNS/memory.txt"
		[ -s "$RUNS/memory.txt" ] && touch "$RUNS/memory.failed" && echo "memory: $(grep -cE "runtime error: |ERROR: |^[A-Z].*(value|size|Invalid)" "$RUNS/memory.txt") reports in $RUNS/memory.txt"
	fi
	FAILED=()
	for f in "$RUNS"/*.failed; do [ -e "$f" ] && FAILED+=("$(basename "$f" .failed)"); done
	[ ${#FAILED[@]} -eq 0 ] && echo "ALL PASSED on the host ($#)" && exit 0
	echo "FAILED on the host: ${FAILED[*]} (logs: $RUNS)" >&2
	exit 1
fi
[ -n "$HOST_CARD" ] && export QOUT=$RUNS/$1 OUT=$RUNS/$1
[ -n "$HOST_CARD" ] || kernel_fresh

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
