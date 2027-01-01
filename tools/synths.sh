#!/bin/bash
#
# The synths of a release's kernel, on one line, as SYNTH_CORE takes them: every folder of src/cores/, the DX7's first,
# but those whose core.mk has a line "# By name only: why" (an experiment: it is built when it is asked for).
# The one place that says so: the release, the card, the patch editor and the docs' lists all ask it.
#
# Usage: SYNTH_CORE="$(tools/synths.sh)" tools/build-hw-all.sh "$PWD" 4
#        tools/synths.sh [-o]      -o: without those under the GPL version 3 only ("# GPL-3.0-only: what" in core.mk)
#
cd "$(dirname "$0")/../src/cores" || exit 1
NOT='^# By name only:'
[ "$1" != -o ] || NOT="$NOT|^# GPL-3.0-only:"
LIST=dexed
for c in */core.mk; do
	c=${c%/core.mk}
	[ "$c" = dexed ] || grep -qE "$NOT" "$c/core.mk" || LIST="$LIST $c"
done
echo "$LIST"
