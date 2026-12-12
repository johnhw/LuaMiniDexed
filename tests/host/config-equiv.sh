#!/bin/bash
#
# Checks the porting script and the new settings loader against the loader
# they replace (Step 11): every minidexed.ini test case
# (tests/gen-config-tests.py) and the last shipped minidexed.ini are read
# by the old lua/config.lua (from git, commit $OLD), converted by
# tools/ini2lua.py and read by the new lua/config.lua; every resolved
# setting must be the same, except for the intended changes (an empty
# number is not set; MIDIButtonNotes is a boolean; defaults retuned since:
# config-equiv.lua retuned). The new defaults
# (src/config/minidexed.lua) must give the last shipped ini's settings, and each
# hardware file (hwconfig/customize.sh) the old one's settings, except for
# the override values the old customize.sh dropped (those the shipped ini
# had commented out: MIDIThru, ChunkSize). On the host, with the
# host LuaJIT ($LUAJIT). Exit status 0 if all are the same.
#
# Usage: tests/host/config-equiv.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
OLD=${OLD:-2830edb}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/old" "$T/ini" "$T/lua"
for m in config properties; do
	git -C "$REPO" show "$OLD:src/lua/$m.lua" > "$T/old/$m.lua" || exit 1
done
python3 "$REPO/tests/gen-config-tests.py" "$T/ini" >/dev/null
git -C "$REPO" show "$OLD:src/minidexed.ini" > "$T/ini/shipped.ini"
for f in "$T"/ini/*.ini; do
	python3 "$REPO/tools/ini2lua.py" config "$f" -o "$T/lua/$(basename "$f" .ini).lua" 2>/dev/null || exit 1
done
# The new defaults (src/config/minidexed.lua) are the last shipped ini's settings
cp "$T/ini/shipped.ini" "$T/ini/zz-defaults.ini"
cp "$REPO/src/config/minidexed.lua" "$T/lua/zz-defaults.lua"
# The hardware files: the old customize.sh's ini files against the new
# Lua files (in the hw/ subdirectories)
mkdir -p "$T/hwold/hwconfig" "$T/hwold/src" "$T/hwnew"
git -C "$REPO" show "$OLD:src/minidexed.ini" > "$T/hwold/src/minidexed.ini"
git -C "$REPO" show "$OLD:hwconfig/customize.sh" > "$T/hwold/hwconfig/customize.sh"
cp "$REPO"/hwconfig/*.override "$T/hwold/hwconfig/"
cp "$REPO"/hwconfig/*.override "$REPO/hwconfig/customize.sh" "$T/hwnew/"
(cd "$T/hwold/hwconfig" && sh customize.sh >/dev/null) || exit 1
(cd "$T/hwnew" && sed -i "s|python3 ../tools/ini2lua.py|python3 $REPO/tools/ini2lua.py|" customize.sh && sh customize.sh >/dev/null) || exit 1
mkdir -p "$T/ini/hw" "$T/lua/hw"
for f in "$T"/hwold/hwconfig/minidexed_*.ini; do
	b=$(basename "$f" .ini)
	cp "$f" "$T/ini/hw/$b.ini"
	cp "$T/hwnew/$b.lua" "$T/lua/hw/$b.lua"
done
# The settings' old names (tools/ini2lua.py INI_NAMES), as a Lua table
python3 -c "
import sys; sys.path.insert(0, '$REPO/tools'); import ini2lua
print('return {' + ', '.join('[\"%s\"] = \"%s\"' % kv for kv in ini2lua.INI_NAMES.items()) + '}')
" > "$T/names.lua" || exit 1
cd "$T" && "$LUAJIT" "$HOST/config-equiv.lua" "$REPO" "$T"
