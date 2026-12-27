#!/bin/bash
#
# A built clone copied in seconds, to build and test in on its own (several agents, each with one:
# notes/agents.md): circle-stdlib is not built again, as a plain cp -a makes it, there and in the
# clone it came from (its Config.mk has absolute paths).
#
# Usage: tools/clone-built.sh FROM TO [BRANCH]     (absolute paths; BRANCH: made at FROM's HEAD)
#   Take one whose last build is of the kind you want (QEMU, or that Pi). Objects of another kind
#   that were left in it are not found out: "file in wrong format" says so. Then delete the .a and .o
#   files under circle-stdlib in the copy.
#
set -e
FROM=${1%/}; TO=${2%/}
[ -d "$FROM/circle-stdlib" ] && [ -n "$TO" ] || { echo "usage: clone-built.sh FROM TO [BRANCH]" >&2; exit 1; }
[ ! -e "$TO" ] || { echo "clone-built.sh: $TO is there already" >&2; exit 1; }
cp -a "$FROM" "$TO"
rm -f "$TO/.git/synced-from"		# (its version is its own: buildinfo.py)
TIME=$(mktemp)
grep -rlIF "$FROM" "$TO/circle-stdlib" --include=Config.mk | while read -r f; do
	touch -r "$f" "$TIME"
	sed -i "s#$FROM#$TO#g" "$f"
	touch -r "$TIME" "$f"		# (or make builds it all again)
done
rm -f "$TIME"
[ -z "$3" ] || git -C "$TO" checkout -q -b "$3"
echo "$TO"
