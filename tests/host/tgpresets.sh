#!/bin/bash
#
# Checks the TG presets (engine.preset, lua/tgpresets.lua) as config.lua
# resolves them on a Pi 4: each preset's and alias's settings, a name in
# any case, the file's own settings replacing the preset's, an HDMI
# device or 8 channels keeping their own chunk size, an unknown name
# warned of. On the host, with the host LuaJIT ($LUAJIT). Exit status 0
# if all pass.
#
# Usage: tests/host/tgpresets.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
"$LUAJIT" "$HOST/tgpresets.lua" "$REPO"
