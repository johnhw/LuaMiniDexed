#!/bin/bash
#
# The regression set run before each commit (see devplan.md): the host
# test of the inflate decoder, then in QEMU the smoke,
# queue, voices and perf tests and the MIDI equivalence suites, in QEMU.
# Each run stops at its "quit" or, if it hangs, at its time limit (QEMU is
# killed). Exit status 0 if all pass. About 4 minutes.
#
# Usage: tests/run-all.sh   (after qemu/build.sh)
#
TESTS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
OUT=$REPO/qemu/out
FAILED=()

run() {
	local name=$1; shift
	"$@" || FAILED+=("$name")
}

run inflate "$TESTS/test-inflate.sh"
"$REPO/qemu/make-sd.sh" >/dev/null
run smoke "$TESTS/run-qemu.sh" -t 60 "$TESTS/cmd/smoke.cmd" "$TESTS/expected/smoke.trace"
for t in queue voices perf; do
	run "$t" "$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/$t.cmd"
done
grep -q "dropped 88" "$OUT/queue.log" || FAILED+=("queue (dropped count)")
for t in voices perf; do
	grep -q "test $t: PASS" "$OUT/$t.log" || FAILED+=("$t (no PASS)")
done
run midi "$TESTS/run-midi.sh"
run parse "$TESTS/run-parse.sh"
run ui "$TESTS/run-ui.sh"
run menu "$TESTS/run-menu.sh"
run boot "$TESTS/run-boot.sh"
run net "$TESTS/run-net.sh"
for t in "$TESTS"/lua/*.lua; do
	name=$(basename "$t" .lua)
	case $name in voices|perf) continue ;; esac	# run above, with their data
	printf "test %s\nquit 0\n" "$name" > "$OUT/test-$name.cmd"
	run "test $name" "$TESTS/run-qemu.sh" -t 120 "$OUT/test-$name.cmd"
	grep -q "test $name: PASS" "$OUT/test-$name.log" || FAILED+=("test $name (no PASS)")
done

if [ ${#FAILED[@]} -eq 0 ]; then
	echo "ALL PASSED"
else
	echo "FAILED: ${FAILED[*]}" >&2
	exit 1
fi
