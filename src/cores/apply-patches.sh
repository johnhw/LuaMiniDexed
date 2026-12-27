#!/bin/sh
#
# Apply MiniDexed's patches to a submodule of a synth core (cores/NAME/upstream: Synth_Dexed, reSID, TinySoundFont), in order.
# Usage: apply-patches.sh [-w] ROOT PATCH...   (prints yes or no)
#   -w  the submodule's lines end in CR LF, the patches' in LF as all our files' do:
#       lines are the same whatever their spaces (what a patch adds ends in LF)
#
# The patches stack (each is a diff against the tree with the ones before it
# applied), so they are applied together: a stamp in the submodule's git
# directory records the set applied. When it differs (a patch was added or
# changed), or the tree is as upstream has it (a checkout took the patches off:
# git submodule update -f, tools/submod.sh), the submodule's tracked files are
# reset and every patch applied again. Local edits to the submodule are lost then: make them in a patch.
#
W=
[ "$1" = -w ] && { W=--ignore-whitespace; shift; }
[ -e "$1/.git" ] || { echo no; exit; }
cd "$1" || { echo no; exit; }
shift
STAMP=$(git rev-parse --git-path minidexed-patches) || { echo no; exit; }
WANT=$(cat "$@" | git hash-object --stdin)
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ] && ! git diff --quiet; then
	echo yes
	exit
fi
git checkout -q -- . || { echo no; exit; }
for p in "$@"; do
	# shellcheck disable=SC2086
	git apply $W "$p" >&2 || { rm -f "$STAMP"; echo no; exit; }
done
echo "$WANT" > "$STAMP"
echo yes
