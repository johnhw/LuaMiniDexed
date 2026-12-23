#!/bin/bash
#
# Runs the host tests (tests/README.md has the list): every tests/host/*.sh
# and tests/host/*/*-test.sh but the helpers (lib.sh, luajit.sh, this), or the ones
# named. A test that cannot run here (a submodule not checked out) exits
# with 77 and is counted as skipped, not passed. Prints a line per test (a
# failure's last 20 lines under it) and a summary.
#
# Usage: tests/host/run.sh [NAME...]   (e.g. schema waves; default: all)
#        tests/host/run.sh --list      their names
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

log=$(mktemp)
trap 'rm -f "$log"' EXIT
PASSED=0 SKIPPED=() FAILED=()
for t in "${TESTS[@]}"; do
	n=$(name "$t")
	bash "$t" > "$log" 2>&1
	case $? in
	0) echo "host $n: passed"; PASSED=$((PASSED + 1)) ;;
	77) echo "host $n: skipped ($(tail -1 "$log"))"; SKIPPED+=("$n") ;;
	*)
		echo "host $n: FAILED"
		grep -v "^ok:" "$log" | tail -20 | sed 's/^/  /'
		FAILED+=("$n")
		;;
	esac
done
echo "host tests: $PASSED passed, ${#SKIPPED[@]} skipped${SKIPPED:+ (${SKIPPED[*]})}, ${#FAILED[@]} failed${FAILED:+ (${FAILED[*]})}"
[ ${#FAILED[@]} -eq 0 ]
