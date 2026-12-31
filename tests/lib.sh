# tests/lib.sh: sourced by the test runners (tests/run-*.sh,
# tests/hw/run-hw.sh). Sets TESTS (this folder), REPO, QOUT (qemu/out, or as it is set:
# where tests/run-qemu.sh writes each run's log and trace) and OUT (the
# runner's output folder: QOUT unless the runner set it). Then:
#
#   expect NAME FILE LABEL      0 if FILE is the expected output
#                               tests/expected/NAME.gz (or FREEZE=1, unless
#                               the runner's STATUS says that a run failed)
#   run NAME CMD...             runs CMD; if it fails, adds NAME to FAILED
#   card [SETTING...]           makes the test card (qemu/make-sd.sh), quietly.
#                               If that fails the runner ends: the card there
#                               is the last suite's, or half of one
#   check LABEL LOG PATTERN     LOG has a line matching PATTERN (grep -E): says
#                               so, or that it FAILED, and sets STATUS=1
#   expect_lines NAME TRACE LABEL CATEGORY...
#                               each category's trace lines ("synth ...") in
#                               $OUT/NAME-CATEGORY, compared with NAME-CATEGORY;
#                               1 if any differs
#   with_settings NAME CMDFILE [run-qemu.sh option...] < LUA
#                               runs CMDFILE with LUA (on stdin) after the
#                               card's minidexed.lua, then puts the card's back
#   check_run NAME              runs smoke, queue or the in-kernel test NAME
#                               (tests/lua/NAME.lua) and compares its output:
#                               smoke's trace, queue's event counts, or for a test that has
#                               tests/expected/test-NAME.gz its hash or its lines "= ..."; a
#                               test must also say PASS; adds to FAILED if it fails.
#                               Its files are in QOUT
#   suites qemu|host            the suites that run-all.sh runs there: every tests/run-NAME.sh, by a line "# Suite: ..."
#                               at its top: "host too" or "host only" (in the host kernel as well, or alone),
#                               "none" (it is run by itself: tests/tranches.txt); without the line, QEMU's alone
#   inkernel_names              the in-kernel tests' names (not the helpers)
#   kernel_fresh                QEMU's kernel (src/kernel8.img) is there and newer than the Lua and
#                               C++ it holds; else says so and the runner ends (STALE_OK=1: only says)
#   jobs_ok N                   N is a number of jobs (1 or more); else says so and the runner ends
#
# Expected outputs: the expected files were the C++ code's output, frozen
# when the Lua code matched it and the C++ originals were removed (the
# Step 4 cleanup). To accept a deliberate change, run the test with
# FREEZE=1, which writes the expected files instead, and check the change
# with git diff --text (zcat). KEEP=DIR copies each output that differs to
# DIR/NAME, to review the whole of a change (the log shows its first 30
# lines).

TESTS=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
REPO=$(cd "$TESTS/.." && pwd)
export QOUT=${QOUT:-$REPO/qemu/out}
OUT=${OUT:-$QOUT}
EXPECTED=$TESTS/expected
export MTOOLS_SKIP_CHECK=1
export BUILD_LIMIT=${BUILD_LIMIT:-60m}	# (a kernel's make: tools/circle-build.sh)
FAILED=()

# (the Lua is inside the kernel: a test of a kernel older than the files tests what they were. agents.md's first trap)
kernel_fresh() {
	local k=$REPO/src/kernel8.img newer
	[ -f "$k" ] || { echo "$(basename "$0"): no QEMU kernel ($k): run qemu/build.sh" >&2; exit 1; }
	newer=$(cd "$REPO/src" && find lua lua_support ./*/lua cores/*/lua -name '*.lua' -newer "$k" 2>/dev/null | head -3
		find . cores -maxdepth 2 \( -name '*.cpp' -o -name '*.h' \) -not -path '*/upstream/*' -newer "$k" | head -3)
	[ -z "$newer" ] && return 0
	echo "$(basename "$0"): src/kernel8.img is older than $(echo $newer | sed 's|\./||g')...: run qemu/build.sh (the Lua is inside the kernel)" >&2
	[ -n "${STALE_OK:-}" ] || exit 1
}
jobs_ok() {
	[[ $1 =~ ^[1-9][0-9]*$ ]] || { echo "$(basename "$0"): -j takes a number of jobs, 1 or more, not \"$1\"" >&2; exit 2; }
}

# A trace without the TG parameters (lines "synth NAME tg=N v=V") that the expected one ($1) knows nothing of, if each stayed at one
# value: a parameter that is new since the freeze, sent with all the others at each load. Which they are goes to stderr
without_new() {
	awk 'NR == FNR { if ($1 == "synth") known[$2]; next }
		$1 == "synth" && NF == 4 && $3 ~ /^tg=/ && $4 ~ /^v=/ && !($2 in known) {
			if (!($2 in value)) value[$2] = $4; else if (value[$2] != $4) moved[$2]
			line[FNR] = $0; new[FNR] = $2; last = FNR; next }
		{ line[FNR] = $0; last = FNR }
		END {
			for (i = 1; i <= last; i++) if (!(i in new) || new[i] in moved) print line[i]
			for (n in value) if (!(n in moved)) print n > "/dev/stderr"
		}' "$1" "$2"
}

expect() {
	local name=$1 file=$2 label=$3
	local exp=$EXPECTED/$name.gz new
	if [ -n "$FREEZE" ]; then
		# (what a run that failed left is no output to freeze)
		if [ "${STATUS:-0}" != 0 ]; then
			echo "$label: the run failed, so not frozen" >&2
			return 1
		fi
		mkdir -p "$(dirname "$exp")"
		gzip -9n -c "$file" > "$exp"
		echo "$label: frozen ($(wc -l < "$file") lines)"
		return 0
	fi
	if [ ! -f "$exp" ]; then
		echo "$label: no expected output $exp" >&2
		return 1
	fi
	if [ ! -s "$file" ] && [ -n "$(zcat "$exp")" ]; then
		echo "$label: no output" >&2
		return 1
	fi
	if cmp -s <(zcat "$exp") "$file"; then
		echo "$label: as expected ($(wc -l < "$file") lines)"
	elif new=$(cmp -s <(zcat "$exp") <(without_new <(zcat "$exp") "$file" 2>/dev/null) && without_new <(zcat "$exp") "$file" 2>&1 >/dev/null) && [ -n "$new" ]; then
		echo "$label: as expected, but for what is new since it was frozen: $(echo $new)"
	else
		echo "$label: DIFFERS from $name" >&2
		if [ -n "$KEEP" ]; then
			mkdir -p "$(dirname "$KEEP/$name")"
			cp "$file" "$KEEP/$name"
		fi
		diff <(zcat "$exp") "$file" | head -30 >&2
		return 1
	fi
}

run() {
	local name=$1; shift
	"$@" || FAILED+=("$name")
}

suites() {
	local f name said
	for f in "$TESTS"/run-*.sh; do
		name=$(basename "$f" .sh); name=${name#run-}
		said=$(sed -n '1,3s/^# Suite: //p' "$f")
		case $1:$said in qemu:|qemu:"host too"|host:"host too"|host:"host only") ;; *) continue ;; esac
		[ -f "$TESTS/lua/$name.lua" ] && name=run-$name		# (there is an in-kernel test of that name)
		echo "$name"
	done
}

card() {
	# (on the host, whose runs have a folder each: a copy of the one that run-all.sh made)
	if [ -n "$HOST_CARD" ] && [ $# = 0 ]; then
		mkdir -p "$QOUT" && cp --sparse=always "$HOST_CARD/sd.img" "$HOST_CARD/minidexed.lua" "$QOUT/"
		return
	fi
	"$REPO/qemu/make-sd.sh" "$@" >/dev/null || { echo "card: qemu/make-sd.sh failed" >&2; exit 1; }
}

check() {
	local suite
	suite=$(basename "$0" .sh)
	if grep -Eq "$3" "$2"; then
		echo "${suite#run-}: $1: as expected"
	else
		echo "${suite#run-}: $1: FAILED (no line matching: $3)"
		STATUS=1
	fi
}

expect_lines() {
	local name=$1 trace=$2 label=$3 cat status=0
	shift 3
	for cat in "$@"; do
		grep "^$cat " "$trace" > "$OUT/$name-$cat"
		expect "$name-$cat" "$OUT/$name-$cat" "$label: $cat lines" || status=1
	done
	return $status
}

with_settings() {
	local name=$1 cmd=$2 status=0
	shift 2
	cat "$OUT/minidexed.lua" - > "$OUT/$name-minidexed.lua"
	mcopy -o -i "$OUT/sd.img" "$OUT/$name-minidexed.lua" ::/minidexed.lua
	"$TESTS/run-qemu.sh" "$@" "$cmd" >/dev/null || status=1
	mcopy -o -i "$OUT/sd.img" "$OUT/minidexed.lua" ::/minidexed.lua	# back
	return $status
}

# The in-kernel tests: tests/lua/*.lua but the helpers
inkernel_names() {
	local t
	for t in "$TESTS"/lua/*.lua; do
		t=$(basename "$t" .lua)
		case $t in check|left|pump|hash|written|screentest|smf|dx7algs|synths) ;; *) echo "$t" ;; esac
	done
}

# What some in-kernel tests need, the one list (QEMU's and the Pi's runs):
# their time limit in seconds (default 120); a wait after the test, before
# quit (ms); whether they make errors on purpose (Lua errors in the log
# then do not fail the run)
inkernel_limit() {
	case $1 in
	perffile) echo 300 ;;	# saves 816 performances, their voices as voice tables: about 90 s in QEMU
	record|rectake) echo 300 ;;	# 17 s of sound as it is played, which a busy computer took seven times as long for
	programs) echo 400 ;;	# loads every performance of the card, twice: 30 s on a Pi, over 120 s in QEMU
	examples) echo 300 ;;	# 38 scripts, as they are played: 120 s was not enough on a Pi
	*) echo 120 ;;
	esac
}
inkernel_wait() {
	case $1 in
	hunt4) echo 50 ;;	# the main loop runs on after it: a pass it once halted in
	esac
}
inkernel_errors_ok() {
	# these make scripts, handlers, settings files, sources and tasks fail on purpose
	case $1 in
	hooks|live|configlua|modmatrix|tempo|sidecar|settings|hunt2|hunt3|hunt4|hunt5-synthlua|hunt5-runtime|hunt5-files|sched|panels|keys|actions) echo 1 ;;
	esac
}

inkernel_arm() {
	# these hash what differs on another processor: on the host they need only pass
	case $1 in
	jit|filters|overdrive|quicknotes) echo 1 ;;
	esac
}

check_run() {
	local name=$1 wait trace
	case $name in
	smoke)
		run smoke "$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/smoke.cmd"
		run "smoke trace" expect smoke "$QOUT/smoke.trace" "smoke: trace"
		;;
	queue)
		run queue "$TESTS/run-qemu.sh" -t 120 "$TESTS/cmd/queue.cmd"
		# the queue's counts after the flood (not the memory use)
		sed -n 's/^.*lua: \(events: .*\); Lua memory.*$/\1/p' "$QOUT/queue.log" > "$QOUT/queue-stats"
		run "queue stats" expect queue "$QOUT/queue-stats" "queue: event counts"
		;;
	*)
		# (HASH_TRACE=1: each value the test hashes is logged, tests/lua/hash.lua)
		trace=; [ -n "$HASH_TRACE" ] && trace='lua require("tests.hash").Trace = true\n'
		wait=$(inkernel_wait "$name")
		[ -n "$wait" ] && wait="wait $wait\n"
		# (the start-up done first: the host kernel is there sooner than that)
		printf "wait until 9000 require('main').settled\n${trace}test %s\n${wait}quit 0\n" "$name" > "$QOUT/test-$name.cmd"
		run "test $name" env LUA_ERRORS_OK="$(inkernel_errors_ok "$name")" \
			"$TESTS/run-qemu.sh" -t "$(inkernel_limit "$name")" "$QOUT/test-$name.cmd"
		if ! grep -q "test $name: PASS" "$QOUT/test-$name.log"; then
			echo "test $name: did not pass" >&2
			[ -n "$FREEZE" ] && return		# (nor is its output frozen then: it was, twice)
			FAILED+=("test $name")
		fi
		# (its checks are its own to judge; the expected file is for one that has data frozen: a hash, or lines "= ...")
		[ -f "$EXPECTED/test-$name.gz" ] || { [ -n "${FAILED[*]}" ] || echo "test $name: passed"; return; }
		sed -n "s/^.*lua: \(test $name: \(hash\|=\) .*\)$/\1/p" "$QOUT/test-$name.log" | tr -d '\r' > "$QOUT/test-$name.hash"
		# (none logged is never as expected, nor to be frozen)
		if [ ! -s "$QOUT/test-$name.hash" ]; then
			echo "test $name: logged no hash" >&2
			FAILED+=("test $name")
			return
		fi
		# (NOT_ARM: tests/hw/run-hw.sh --sim, the host kernel by a Pi's runner)
		if [ -n "$HOST_CARD$NOT_ARM" ] && [ -n "$(inkernel_arm "$name")" ]; then
			echo "test $name: passed (its hash is of an Arm's samples or code)"
			return
		fi
		run "test $name" expect "test-$name" "$QOUT/test-$name.hash" "test $name"
		;;
	esac
}
