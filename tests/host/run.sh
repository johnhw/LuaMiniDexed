#!/bin/bash
#
# Runs the host tests (tests/README.md has the list): every tests/host/*.sh
# and tests/host/*/*-test.sh but the helpers (lib.sh, luajit.sh, this), or the ones
# named. A test that cannot run here (a submodule not checked out) exits
# with 77 and is counted as skipped, not passed. Prints a line per test (a
# failure's last 20 lines under it) and a summary.
#
# Usage: tests/host/run.sh [-j N] [NAME...]   (e.g. schema waves; default: all). N at a time: half the processors
#        tests/host/run.sh @cores ...  @cores: each that a synth core has of its own (tests/host/NAME of src/cores/NAME)
#        tests/host/run.sh --list [NAME...]     their names; or what those stand for
#   needs a host LuaJIT (tests/host/luajit.sh finds it), g++ and python3
#
# Exit status 0 if none failed.
#
HOST=$(cd "$(dirname "$0")" && pwd)
TESTS=()
for t in "$HOST"/*.sh "$HOST"/*/*-test.sh; do
	case $(basename "$t") in lib.sh|luajit.sh|run.sh) continue ;; esac
	TESTS+=("$t")
done
# A test's name: its folder's (waves), or its file's (schema)
name() { case $1 in "$HOST"/*/*) basename "$(dirname "$1")" ;; *) basename "$1" .sh ;; esac; }

JOBS=${JOBS:-$((($(nproc) + 1) / 2))}
if [ "$1" = -j ]; then
	[[ ${2:-} =~ ^[1-9][0-9]*$ ]] || { echo "run.sh: -j takes a number of jobs, 1 or more, not \"${2:-}\"" >&2; exit 2; }
	JOBS=$2 && shift 2
fi
# @cores among the names: a new core's test is then in the row that has it
NAMES=()
for a in "$@"; do
	[ "$a" = @cores ] || { NAMES+=("$a"); continue; }
	for c in "$HOST"/../../src/cores/*/core.mk; do
		c=$(basename "$(dirname "$c")")
		[ ! -e "$HOST/$c/$c-test.sh" ] || NAMES+=("$c")
	done
done
set -- "${NAMES[@]}"
[ "$1" != --list ] || [ $# = 1 ] || { shift; printf '%s\n' "$@"; exit; }
if [ "$1" = --list ]; then
	for t in "${TESTS[@]}"; do name "$t"; done
	exit
fi
if [ $# -gt 0 ]; then
	WANT=" $* " PICKED=()
	for t in "${TESTS[@]}"; do [[ $WANT == *" $(name "$t") "* ]] && PICKED+=("$t"); done
	[ ${#PICKED[@]} -eq $# ] || { echo "run.sh: no such host test among: $*" >&2; exit 2; }
	TESTS=("${PICKED[@]}")
fi

DIR=$(mktemp -d)
trap 'rm -rf "$DIR"' EXIT
# One test: its line, and the end of a failure's output
one() {
	local n; n=$(name "$1")
	bash "$1" > "$DIR/$n.log" 2>&1
	case $? in
	0) echo "host $n: passed"; touch "$DIR/$n.passed" ;;
	77) echo "host $n: skipped ($(tail -1 "$DIR/$n.log"))"; touch "$DIR/$n.skipped" ;;
	*) printf '%s\n' "host $n: FAILED" "$(grep -v "^ok:" "$DIR/$n.log" | tail -20 | sed 's/^/  /')"; touch "$DIR/$n.failed" ;;
	esac
}
export -f one name; export HOST DIR
printf '%s\n' "${TESTS[@]}" | xargs -P "$JOBS" -I{} bash -c 'one "$1"' - {}
XARGS=$?
ended() { (cd "$DIR" && for f in *."$1"; do [ -e "$f" ] && basename "$f" ".$1"; done); }
mapfile -t PASSED < <(ended passed); mapfile -t SKIPPED < <(ended skipped); mapfile -t FAILED < <(ended failed)
echo "host tests: ${#PASSED[@]} passed, ${#SKIPPED[@]} skipped${SKIPPED:+ (${SKIPPED[*]})}, ${#FAILED[@]} failed${FAILED:+ (${FAILED[*]})}"
# (each asked for has ended one way or the other: else xargs did not run them all, and that is no pass)
ENDED=$((${#PASSED[@]} + ${#SKIPPED[@]} + ${#FAILED[@]}))
[ $ENDED -eq ${#TESTS[@]} ] || { echo "host tests: $ENDED of ${#TESTS[@]} ended (xargs: $XARGS)" >&2; exit 1; }
[ ${#FAILED[@]} -eq 0 ]
