#!/bin/bash
#
# How a synth core's submodule gets our diffs (src/cores/apply-patches.sh), in small repositories made here:
# they go on in the order of patches/series, once; and again if a checkout has taken them off (tools/submod.sh), if a diff changed, or if the submodule
# moved. And tools/sync-to-build-clone.sh stops at a clone that has not the submodules of the tree.
#
# Usage: tests/host/corepatches.sh
#
REPO=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0
export GIT_CONFIG_COUNT=3 GIT_CONFIG_KEY_0=protocol.file.allow GIT_CONFIG_VALUE_0=always \
	GIT_CONFIG_KEY_1=user.name GIT_CONFIG_VALUE_1=test GIT_CONFIG_KEY_2=user.email GIT_CONFIG_VALUE_2=test@localhost
expect() {	# WHAT TREE TEXT
	local said; said=$(sh "$T/cores/apply-patches.sh" a "$2")
	if [ "$said" = yes ] && [ "$(cat "$2/f.c")" = "$3" ]; then echo "ok: $1"
	else echo "FAILED: $1: said $said, and the file is $(cat "$2/f.c")"; STATUS=1; fi
	[ "$(cat "$2/new.c")" = "${3% edited}" ] || { echo "FAILED: $1: the file that a diff adds"; STATUS=1; }
}
mkdir -p "$T/cores/a/patches"
cp "$REPO/src/cores/apply-patches.sh" "$T/cores/"
printf 'z.diff\na.diff\n' > "$T/cores/a/patches/series"		# (the order is its, not the names')
patch_to() {
	(cd "$T/lib" && echo first > f.c && echo "$1" > new.c && git add -N new.c && git diff > "$T/cores/a/patches/z.diff" &&
		git add . && echo "$1" > f.c && git diff > "$T/cores/a/patches/a.diff"; git reset -q --hard)
}
{
	git init -q "$T/lib" && cd "$T/lib" && echo upstream > f.c && git add . && git commit -qm 1
	git init -q "$T/tree" && cd "$T/tree" && git submodule add -q --name lib "$T/lib" lib && git commit -qm 1
	git clone -q --recurse-submodules "$T/tree" "$T/clone"
} 2>/dev/null || { echo "FAILED: the repositories"; exit 1; }
cd "$T/clone" || exit 1
patch_to ours
expect "the diff goes on" "$T/clone/lib" ours
expect "and stays" "$T/clone/lib" ours
sed -i 's/$/ edited/' lib/f.c
expect "an edit being worked on stays" "$T/clone/lib" "ours edited"
sh "$T/cores/apply-patches.sh" a "$T/clone/lib" 2>&1 >/dev/null | grep -q "edits that are in no diff" && echo "ok: and is said" ||
	{ echo "FAILED: an edit is not said"; STATUS=1; }
git submodule update -q --init --recursive -f
expect "it goes on again after submod.sh's checkout" "$T/clone/lib" ours
patch_to other
expect "a diff that changed" "$T/clone/lib" other
(cd "$T/tree" && mkdir -p cores/a && git mv lib cores/a/upstream && git commit -qm 2)
git pull -q 2>/dev/null; git submodule update -q --init --recursive -f
expect "a submodule that moved" "$T/clone/cores/a/upstream" other

# The sync, from a tree with that submodule to clones with it, without it, and at another commit
mkdir -p "$T/tree/tools" "$T/tree/src/lua"
cp "$REPO/tools/sync-to-build-clone.sh" "$T/tree/tools/"
echo new > "$T/tree/src/lua/x.lua"
sync() { bash "$T/tree/tools/sync-to-build-clone.sh" "$1" > "$T/log" 2>&1; }
{ sync "$T/clone" && [ -f "$T/clone/src/lua/x.lua" ]; } && echo "ok: a clone with the submodule is synced" ||
	{ echo "FAILED: the sync to a clone with the submodule"; cat "$T/log"; STATUS=1; }
git clone -q "$T/tree" "$T/bare"
refused() {	# WHAT CLONE
	if ! sync "$2" && grep -q "cores/a/upstream" "$T/log" && [ ! -e "$2/src/lua/x.lua" ]; then echo "ok: $1 is refused"
	else echo "FAILED: $1 is not refused"; cat "$T/log"; STATUS=1; fi
}
refused "a clone without it" "$T/bare"
git config -f "$T/tree/.gitmodules" submodule.lib.only PART	# (one that only a build with PART=1 has)
{ sync "$T/bare" && ! PART=1 sync "$T/bare"; } && echo "ok: a clone without one that it does not need is synced" ||
	{ echo "FAILED: the sync to a clone without a submodule that it does not need"; cat "$T/log"; STATUS=1; }
git config -f "$T/tree/.gitmodules" --unset submodule.lib.only
rm "$T/clone/src/lua/x.lua"
(cd "$T/clone/cores/a/upstream" && git commit -qam other)
refused "a clone with another commit of it" "$T/clone"
exit $STATUS
