#!/bin/bash
#
# The regression set run before each commit (see notes/testing.md): the host
# test of the inflate decoder, then in QEMU the smoke and queue tests, the
# in-kernel tests (tests/lua/*.lua) and the suites. Their output is
# compared with the expected output in tests/expected/ (see
# tests/expected.sh; FREEZE=1 accepts the current output instead). Each
# run stops at its "quit" or, if it hangs, at its time limit (QEMU is
# killed). Exit status 0 if all pass. About 30 minutes.
#
# Usage: tests/run-all.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
. "$TESTS/expected.sh"
FAILED=()

run() {
	local name=$1; shift
	"$@" || FAILED+=("$name")
}

run inflate "$TESTS/test-inflate.sh"
# shellcheck disable=SC2086
"$REPO/qemu/make-sd.sh" >/dev/null
run smoke "$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/smoke.cmd"
run "smoke trace" expect smoke "$OUT/smoke.trace" "smoke: trace"
run queue "$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/queue.cmd"
# the queue's counts after the flood (not the memory use)
sed -n 's/^.*lua: \(events: .*\); Lua memory.*$/\1/p' "$OUT/queue.log" > "$OUT/queue-stats"
run "queue stats" expect queue "$OUT/queue-stats" "queue: event counts"

# The in-kernel tests: each logs a hash of its results
for t in "$TESTS"/lua/*.lua; do
	name=$(basename "$t" .lua)
	case $name in hash|screentest) continue ;; esac	# helpers
	# (hunt4: the main loop runs on after it: a pass it once halted in)
	wait=; [ "$name" == hunt4 ] && wait="wait 50\n"
	printf "test %s\n${wait}quit 0\n" "$name" > "$OUT/test-$name.cmd"
	# these tests make scripts, handlers, settings files, sources and tasks fail on purpose
	errors_ok=; case $name in hooks|live|configlua|modmatrix|tempo|sidecar|settings|hunt2|hunt3|hunt4|sched|panels|keys|actions) errors_ok=1 ;; esac
	# perffile saves 816 performances, their voices as voice tables: about 90 s here
	limit=120; [ "$name" == perffile ] && limit=300
	run "test $name" env LUA_ERRORS_OK=$errors_ok "$TESTS/run-qemu.sh" -t $limit "$OUT/test-$name.cmd"
	sed -n "s/^.*lua: \(test $name: hash .*\)$/\1/p" "$OUT/test-$name.log" | tr -d '\r' > "$OUT/test-$name.hash"
	run "test $name" expect "test-$name" "$OUT/test-$name.hash" "test $name"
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
run debug "$TESTS/run-debug.sh"

if [ ${#FAILED[@]} -eq 0 ]; then
	echo "ALL PASSED"
else
	echo "FAILED: ${FAILED[*]}" >&2
	exit 1
fi
