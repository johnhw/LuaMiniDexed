#!/bin/bash
#
# Whether the patch editor's engine (site/engine.wasm) is of the sources as they are:
# wasm/built-from has the SHA-256 of each that it was built from. Exit status 1 if one has
# changed since: patch_editor/wasm/build.sh makes it again (25 s, with Emscripten).
#
# Usage: patch_editor/tests/engine-built-from.sh
#
cd "$(dirname "$0")/../.." || exit 1
changed=$(sha256sum --quiet -c patch_editor/wasm/built-from 2>/dev/null | sed 's/: FAILED.*//' | tr '\n' ' ')
if [ -n "$changed" ]; then
	echo "engine: OLDER than its sources ($changed): run patch_editor/wasm/build.sh, and commit what it makes"
	exit 1
fi
echo "engine: built from the sources as they are"
