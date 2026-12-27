#!/bin/sh
#
# Puts our diffs on a synth core's submodule (cores/NAME/upstream), in the order of cores/NAME/patches/series.
# Usage: apply-patches.sh NAME [ROOT]   (prints yes or no; ROOT: another checkout of that upstream)
#
# The build, the host tests and the tools all come here. The diffs stack (each is against the tree with the
# ones before it), so they are applied together: a stamp in the submodule's git directory records the set.
# When it differs (a diff was added or changed), or the tree is as upstream has it (a checkout took them off:
# git submodule update -f, tools/submod.sh), the submodule is put back as upstream has it and every diff goes
# on again. Edits in the submodule that are in no diff are lost then, new files too.
#
CORE=$(cd "$(dirname "$0")/$1" && pwd) || { echo no; exit; }
ROOT=${2:-$CORE/upstream}
[ -e "$ROOT/.git" ] && [ -f "$CORE/patches/series" ] || { echo no; exit; }
set --
while read -r p; do
	[ -z "$p" ] || set -- "$@" "$CORE/patches/$p"
done < "$CORE/patches/series"
cd "$ROOT" || { echo no; exit; }
STAMP=$(git rev-parse --git-path minidexed-patches) || { echo no; exit; }
WANT=$(cat "$@" | git hash-object --stdin)
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ] && ! git diff --quiet; then
	echo yes
	exit
fi
rm -f "$STAMP"
git checkout -q -- . && git clean -fdq -e '*.o' -e '*.d' || { echo no; exit; }
for p in "$@"; do
	# (upstream's lines may end in CR LF, ours all end in LF)
	git apply --ignore-whitespace "$p" >&2 || { echo no; exit; }
done
echo "$WANT" > "$STAMP"
echo yes
