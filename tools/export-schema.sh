#!/bin/bash
#
# Remakes tools/schema.json (the settings and TG schemas, for
# tools/ini2lua.py) from src/lua/configschema.lua and src/lua/perffile.lua, and
# from it src/config/minidexed.lua (every setting with its default). Run
# after changing a setting. Needs a host LuaJIT ($LUAJIT).
#
TOOLS=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$TOOLS/.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
python3 "$TOOLS/gen-fxparams.py" "$REPO" || exit 1	# the effects' rows (C++'s tables)
"$LUAJIT" "$TOOLS/export-schema.lua" "$REPO" > "$TOOLS/schema.json.new" || exit 1
mv "$TOOLS/schema.json.new" "$TOOLS/schema.json"
python3 "$TOOLS/ini2lua.py" config --defaults -o "$REPO/src/config/minidexed.lua"
