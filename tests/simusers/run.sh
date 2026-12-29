#!/bin/bash
#
# Made-up users at a made-up Pi go through the walkthrough of new hardware, on all of this computer's
# cores: what went wrong, grouped, and how many of each kind have everything working in the end. A help
# while the walkthrough is worked on, not part of any suite: a user's trial takes a second or so, and
# rates move by chance (notes/simulated-users.md).
#
# Usage: tests/simusers/run.sh [-k KIND] [-s FIRST] [COUNT]     (40 users from seed 1, of every kind)
#        tests/simusers/run.sh -v SEED [-k KIND]                one again, with its log (-k: as in the first run)
#   KIND: good mild confused chaos absent leaves hostile, or lcd lcdslip: nothing to read but a small display
#   KEEP=DIR   the lines of every user go there
#
# It plays a copy of the Lua, so that it can be edited meanwhile, and two runs do not meet. Exit status 0 if
# no user met a fault of ours.
#
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
KIND=any FIRST=1 SEED=
while getopts "k:s:v:" opt; do
	case $opt in
	k) KIND=$OPTARG ;;
	s) FIRST=$OPTARG ;;
	v) SEED=$OPTARG ;;
	*) sed -n '2,/^[^#]/{/^#/s/^# \{0,1\}//p}' "$0" >&2; exit 2 ;;
	esac
done
shift $((OPTIND - 1))
COUNT=${1:-40}
HOST=$REPO/tests/host
. "$HOST/luajit.sh"
T=$(mktemp -d) || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/repo/src" && cp -r "$REPO/src/lua" "$T/repo/src/" || exit 2
for d in "$REPO"/src/cores/*/lua; do mkdir -p "$T/repo/src/cores/$(basename "$(dirname "$d")")" && cp -r "$d" "$T/repo/src/cores/$(basename "$(dirname "$d")")/"; done
if [ -n "$SEED" ]; then
	"$LUAJIT" "$HERE/walkthrough.lua" "$T/repo" "$T" "$SEED" 1 "$KIND" v
	exit
fi
JOBS=${JOBS:-$(nproc)}; [ "$JOBS" -gt "$COUNT" ] && JOBS=$COUNT
for ((i = 0; i < JOBS; i++)); do
	mkdir "$T/$i"
	from=$((FIRST + COUNT * i / JOBS)) to=$((FIRST + COUNT * (i + 1) / JOBS))
	timeout -k 5 1800 "$LUAJIT" "$HERE/walkthrough.lua" "$T/repo" "$T/$i" $from $((to - from)) "$KIND" > "$T/out$i.txt" 2>&1 &
done
wait
[ -n "$KEEP" ] && mkdir -p "$KEEP" && cp "$T"/out*.txt "$KEEP/"
cat "$T"/out*.txt | python3 "$HERE/sum.py" "$COUNT"
