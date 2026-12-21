#!/bin/bash
#
# Remakes tools/schema.json (the settings and TG schemas, for
# tools/ini2lua.py) from src/lua/configschema.lua and src/lua/perffile.lua, and
# from it src/config/minidexed.lua (every setting with its default); and
# the patch editor's patch_editor/site/schema.json and demo/rom.json
# (tools/export-editor-schema.lua). Run after changing a setting or a
# voice field. Needs a host LuaJIT ($LUAJIT).
#
TOOLS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TOOLS/.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
python3 "$TOOLS/gen-fxparams.py" "$REPO" || exit 1	# the effects' rows (C++'s tables)
"$LUAJIT" "$TOOLS/export-schema.lua" "$REPO" > "$TOOLS/schema.json.new" || exit 1
mv "$TOOLS/schema.json.new" "$TOOLS/schema.json"
python3 "$TOOLS/ini2lua.py" config --defaults -o "$REPO/src/config/minidexed.lua"
"$LUAJIT" "$TOOLS/export-editor-schema.lua" "$REPO" > "$REPO/patch_editor/site/schema.json.new" || exit 1
mv "$REPO/patch_editor/site/schema.json.new" "$REPO/patch_editor/site/schema.json"
"$LUAJIT" "$TOOLS/export-editor-schema.lua" "$REPO" rom > "$REPO/patch_editor/site/demo/rom.json.new" || exit 1
mv "$REPO/patch_editor/site/demo/rom.json.new" "$REPO/patch_editor/site/demo/rom.json"
