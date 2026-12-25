#!/bin/sh
#
# Apply MiniDexed's patches to a submodule (Synth_Dexed, reSID), in order.
# Usage: apply-patches.sh ROOT PATCH...   (prints yes or no)
#
# The patches stack (each is a diff against the tree with the ones before it
# applied), so they are applied together: a stamp in the submodule's git
# directory records the set applied. When it differs (a patch was added or
# changed), the submodule's tracked files are reset and every patch applied
# again. Local edits to the submodule are lost then: make them in a patch.
#
[ -e "$1/.git" ] || { echo no; exit; }
cd "$1" || { echo no; exit; }
shift
STAMP=$(git rev-parse --git-path minidexed-patches) || { echo no; exit; }
WANT=$(cat "$@" | git hash-object --stdin)
if [ -f "$STAMP" ] && [ "$(cat "$STAMP")" = "$WANT" ]; then
	echo yes
	exit
fi
git checkout -q -- . || { echo no; exit; }
for p in "$@"; do
	git apply "$p" >&2 || { rm -f "$STAMP"; echo no; exit; }
done
echo "$WANT" > "$STAMP"
echo yes
