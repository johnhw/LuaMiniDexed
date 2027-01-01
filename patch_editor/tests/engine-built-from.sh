#!/bin/bash
#
# Whether the patch editor's engine (site/engine.wasm) is of the sources as they are:
# wasm/built-from has the SHA-256 of each that it was built from. Exit status 1 if one has
# changed since: patch_editor/wasm/build.sh makes it again (25 s, with Emscripten).
#
# Usage: patch_editor/tests/engine-built-from.sh
#
cd "$(dirname "$0")/../.." || exit 1
# (a synth core's submodule: with our diffs on it, as it was built; one that is not checked out is not looked at)
LIST=$(cat patch_editor/wasm/built-from)
[ -n "$LIST" ] || { echo "engine: not known what it was built from (patch_editor/wasm/built-from is empty or gone): run patch_editor/wasm/build.sh"; exit 1; }
for u in $(grep -o 'src/cores/[a-z0-9]*/upstream/' patch_editor/wasm/built-from | sort -u); do
	c=${u#src/cores/} c=${c%%/*}
	if [ -e "${u}.git" ]; then sh src/cores/apply-patches.sh "$c" > /dev/null
	else LIST=$(echo "$LIST" | grep -v " $u") && echo "engine: $u is not checked out, and not compared"; fi
done
changed=$(echo "$LIST" | sha256sum --quiet -c 2>/dev/null | sed 's/: FAILED.*//' | tr '\n' ' ')
if [ -n "$changed" ]; then
	echo "engine: OLDER than its sources ($changed): run patch_editor/wasm/build.sh, and commit what it makes"
	exit 1
fi
echo "engine: built from the sources as they are"
