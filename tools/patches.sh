#!/bin/bash
#
# MiniDexed's changes to Circle, its Wi-Fi's hostap and circle-stdlib: the one place that puts them on a tree.
# They are src/patches/SET-NAME.diff (SET: circle, hostap or stdlib), each a commit as a file: "SET-NAME: what is
# so now", why, and the change. src/patches/series has their order, for each is against the tree with those before it.
#
# Usage: tools/patches.sh out         to work on them: a branch "minidexed" in each submodule, a commit for each diff
#        tools/patches.sh in          the branches back into the diffs and the series; then apply
#        tools/patches.sh apply       the submodules' working trees with the diffs on, for a build. Edits there go
#        tools/patches.sh copy SET DIR [PATH...]       (the host tests) that tree, or these files and folders of it,
#        tools/patches.sh upstream SET DIR [PATH...]   in DIR; or as upstream has it. The working tree is not looked at
#
# While they are out, the build and the tests take the branches as they are committed. To change a diff: edit its files,
# `git commit --fixup COMMIT`, then `git rebase -i --autosquash minidexed-base`. A new one is a commit named as above.
# To move to a newer Circle: `git rebase --onto NEW minidexed-base && git branch -f minidexed-base NEW`, and the pin
# in tools/submod.sh.
#
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
P=$REPO/src/patches
Sets="stdlib circle hostap"

die() { echo "patches.sh: $*" >&2; exit 1; }

# The submodule of a set (Dir), its diffs in order (Diffs), and the commit they are against (Base)
use() {
	case $1 in
	stdlib) Dir=$REPO/circle-stdlib ;;
	circle) Dir=$REPO/circle-stdlib/libs/circle ;;
	hostap) Dir=$REPO/circle-stdlib/libs/circle/addon/wlan/hostap ;;
	*)	die "no set '$1' (of: $Sets)" ;;
	esac
	[ -e "$Dir/.git" ] || die "$Dir is not checked out (tools/submod.sh)"
	Diffs=$(grep "^$1-" "$P/series" || true)
	Out=; Base=HEAD
	if git -C "$Dir" rev-parse -q --verify refs/heads/minidexed > /dev/null; then
		[ "$(git -C "$Dir" symbolic-ref -q --short HEAD)" = minidexed ] ||
			die "the diffs are out in $Dir, and its branch minidexed is not checked out (or: git branch -D minidexed)"
		Out=1; Base=minidexed-base
	fi
}

# The submodule as Base has it
reset_tree() { git -C "$Dir" checkout -q -- . && git -C "$Dir" clean -fdq; }

do_out() {
	use "$1"
	[ -z "$Out" ] || { echo "$1: out already"; return; }
	reset_tree
	git -C "$Dir" branch -f minidexed-base HEAD
	git -C "$Dir" checkout -q -b minidexed
	local d
	for d in $Diffs; do
		git -C "$Dir" apply --index --whitespace=nowarn "$P/$d" || die "$d does not apply"
		sed '/^diff --git /,$d' "$P/$d" |
			git -C "$Dir" -c user.name=MiniDexed -c user.email=minidexed@localhost commit -q --no-verify -F -
	done
	echo "$1: $(wc -w <<< "$Diffs") commits on the branch minidexed of $Dir"
}

do_in() {
	use "$1"
	[ -n "$Out" ] || { echo "$1: not out"; return; }
	git -C "$Dir" diff --quiet --ignore-submodules HEAD || die "$Dir has changes that are not committed"
	local c d all=
	for c in $(git -C "$Dir" rev-list --reverse "$Base..HEAD"); do
		d=$(git -C "$Dir" log -1 --format=%s "$c" | sed -n "s/^\($1-[A-Za-z0-9-]*\): .*/\1.diff/p")
		[ -n "$d" ] || die "$Dir: commit $(git -C "$Dir" log -1 --format='%h "%s"' "$c") is not named '$1-NAME: ...'"
		[[ $'\n'$all != *$'\n'$d$'\n'* ]] || die "$Dir: two commits are $d"
		all+=$d$'\n'
	done
	for d in $Diffs; do rm -f "$P/$d"; done
	for c in $(git -C "$Dir" rev-list --reverse "$Base..HEAD"); do
		d=$(git -C "$Dir" log -1 --format=%s "$c" | sed 's/:.*//').diff
		{ git -C "$Dir" log -1 --format=%B "$c"; git -C "$Dir" diff-tree -p --abbrev=10 --no-renames "$c^" "$c"; } > "$P/$d"
	done
	{ printf %s "$all"; grep -v "^$1-" "$P/series" || true; } > "$P/series.new"
	mv "$P/series.new" "$P/series"
	git -C "$Dir" checkout -q --detach minidexed-base
	git -C "$Dir" branch -q -D minidexed minidexed-base
	echo "$1: $(wc -w <<< "$all") diffs"
}

do_apply() {
	use "$1"
	[ -z "$Out" ] || { echo "$1: as it is on the branch minidexed"; return; }
	reset_tree
	local d
	for d in $Diffs; do git -C "$Dir" apply --whitespace=nowarn "$P/$d" || die "$d does not apply"; done
}

# copy SET DIR [PATH...]; with Diffs empty and Tree Base, as upstream has it
do_copy() {
	local to=$2 paths=("${@:3}") p d only=()
	mkdir -p "$to"
	git -C "$Dir" archive "$Tree" "${paths[@]}" | tar x -C "$to"
	for p in "${paths[@]}"; do only+=(--include="$p" --include="$p/*"); done
	# (git, in a folder of a repository, leaves out what is not in it: so it is to see none)
	export GIT_CEILING_DIRECTORIES; GIT_CEILING_DIRECTORIES=$(cd "$to/.." && pwd -P)
	for d in $Diffs; do
		(cd "$to" && git apply --whitespace=nowarn "${only[@]}" "$P/$d") || die "$d does not apply"
	done
}

case $1 in
out|apply)	for s in $Sets; do "do_$1" $s; done ;;
in)		for s in $Sets; do do_in $s; done
		for s in $Sets; do do_apply $s; done ;;
copy)		use "$2"; Tree=HEAD; [ -z "$Out" ] || Diffs=; do_copy "${@:2}" ;;
upstream)	use "$2"; Tree=$Base; Diffs=; do_copy "${@:2}" ;;
*)		sed -n '3,/^set -e/s/^# \?//p' "$0"; exit 1 ;;
esac
