#!/bin/bash
#
# Checks that tools/schema.json (what tools/ini2lua.py reads) and
# src/config/minidexed.lua are what tools/export-schema.sh makes from
# src/lua/configschema.lua and src/lua/perffile.lua now. On the host, with the
# host LuaJIT ($LUAJIT). Exit status 0 if they are.
#
# Usage: tests/host/schema.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
STATUS=0
"$LUAJIT" "$REPO/tools/export-schema.lua" "$REPO" > "$T/schema.json" || exit 1
if ! cmp -s <(tr -d '\r' < "$REPO/tools/schema.json") "$T/schema.json"; then
	echo "tools/schema.json is not current: run tools/export-schema.sh"
	STATUS=1
fi
python3 "$REPO/tools/ini2lua.py" config --defaults -o "$T/minidexed.lua" || exit 1
if ! cmp -s <(tr -d '\r' < "$REPO/src/config/minidexed.lua") "$T/minidexed.lua"; then
	echo "src/config/minidexed.lua is not current: run tools/export-schema.sh"
	STATUS=1
fi
[ $STATUS = 0 ] && echo "schema: current"
exit $STATUS
