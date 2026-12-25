#!/bin/sh
#
# Apply MiniDexed's patches to the Synth_Dexed submodule, in order.
# Usage: apply-synth-dexed.sh SYNTH_DEXED_ROOT [PATCH...]   (prints yes or no)
#   with no PATCH, the build's list, in its order (SYNTH_DEXED_PATCHES in
#   src/cores/dexed/core.mk): the host tests and tools use that
#
# The patches stack (each is a diff against the tree with the ones before it
# applied), so they are applied together: a stamp in the submodule's git
# directory records the set applied. When it differs (a patch was added or
# changed), the submodule's tracked files are reset and every patch applied
# again. Local edits to Synth_Dexed are lost then: make them in a patch.
#
HERE=$(cd "$(dirname "$0")" && pwd)
cd "$1" || { echo no; exit; }
shift
if [ $# -eq 0 ]; then
	for p in $(sed -n 's/^SYNTH_DEXED_PATCHES := $(foreach p,\([^,]*\),.*/\1/p' "$HERE/../cores/dexed/core.mk"); do
		set -- "$@" "$HERE/synth-dexed-$p.diff"
	done
	[ $# -gt 0 ] || { echo "apply-synth-dexed.sh: no SYNTH_DEXED_PATCHES in cores/dexed/core.mk" >&2; echo no; exit; }
fi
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
