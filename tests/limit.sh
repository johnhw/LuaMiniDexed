#!/bin/bash
#
# Runs a command (one process) for at most SECS of processor time, and at most six times that by the clock: a limit that ends a hung test
# and no sound one that has to share the computer. (A plain timeout ended those, on a day with three agents at work.)
#
# Usage: tests/limit.sh SECS COMMAND...     Exit status: the command's; 152 or 124 when it was ended, which is said too
#
SECS=$1; shift
(ulimit -S -t "$SECS" && exec timeout -k 5 $((SECS * 6)) "$@")
STATUS=$?
case $STATUS in
152) echo "limit.sh: ended after $SECS s of processor time" >&2 ;;
124|137) echo "limit.sh: ended after $((SECS * 6)) s, hung" >&2 ;;
esac
exit $STATUS
