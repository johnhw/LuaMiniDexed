#!/bin/sh
#
# Apply MiniDexed's patches to the Synth_Dexed submodule, in order.
# Usage: apply-synth-dexed.sh SYNTH_DEXED_ROOT [PATCH...]   (prints yes or no)
#   with no PATCH, the build's list, in its order (SYNTH_DEXED_PATCHES in
#   src/cores/dexed/core.mk): the host tests and tools use that
#
# How: apply-patches.sh. Local edits to Synth_Dexed are lost: make them in a patch.
#
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$1
shift
if [ $# -eq 0 ]; then
	for p in $(sed -n 's/^SYNTH_DEXED_PATCHES := $(foreach p,\([^,]*\),.*/\1/p' "$HERE/../cores/dexed/core.mk"); do
		set -- "$@" "$HERE/synth-dexed-$p.diff"
	done
	[ $# -gt 0 ] || { echo "apply-synth-dexed.sh: no SYNTH_DEXED_PATCHES in cores/dexed/core.mk" >&2; echo no; exit; }
fi
exec sh "$HERE/../cores/apply-patches.sh" "$ROOT" "$@"
