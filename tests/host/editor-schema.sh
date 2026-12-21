#!/bin/bash
#
# Checks that the patch editor's schema (patch_editor/site/schema.json) and
# its ROM bank (patch_editor/site/demo/rom.json) are what
# tools/export-editor-schema.lua makes from the Pi's Lua now. On the
# host, with the host LuaJIT ($LUAJIT). Exit status 0 if it is.
#
# Usage: tests/host/editor-schema.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
"$LUAJIT" "$REPO/tools/export-editor-schema.lua" "$REPO" > "$T/schema.json" || exit 1
if ! cmp -s <(tr -d '\r' < "$REPO/patch_editor/site/schema.json") "$T/schema.json"; then
	echo "patch_editor/site/schema.json is not current: run tools/export-schema.sh"
	exit 1
fi
"$LUAJIT" "$REPO/tools/export-editor-schema.lua" "$REPO" rom > "$T/rom.json" || exit 1
if ! cmp -s <(tr -d '\r' < "$REPO/patch_editor/site/demo/rom.json") "$T/rom.json"; then
	echo "patch_editor/site/demo/rom.json is not current: run tools/export-schema.sh"
	exit 1
fi
echo "editor schema: current"
