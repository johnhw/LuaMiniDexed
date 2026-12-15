#!/bin/bash
#
# Checks that the defaults C++ keeps for its settings (core/config.h,
# CONFIG_FIELDS: used only if no config.lua loads) are lua/config.lua's,
# as it resolves an empty settings file on a Pi 4. On the host, with the
# host LuaJIT ($LUAJIT). Exit status 0 if all are the same.
#
# Usage: tests/host/config-defaults.sh
#
HOST=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HOST/../.." && pwd)
LUAJIT=${LUAJIT:-$HOME/build/luajit-host/src/luajit}
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
python3 - "$REPO/src/core/config.h" > "$T/cpp.lua" <<'PY' || exit 1
import re, sys
text = open(sys.argv[1]).read()
# The Pi 4's values of the constants the defaults name (config.h: the
# RASPPI == 4 and multi-core branches); config-defaults.lua gives the
# platform the same
consts = {"DefToneGenerators": 16, "DefaultNotes": 32, "CONFIG_DEF_CHUNKSIZE": 256}
for name, value in re.findall(r"#define\s+(SPI_\w+)\s+(\d+)", text):
    consts[name] = int(value)
rows = re.findall(r'^\s*(N|B|S|IP)\s*\(\s*(\w+),\s*"([^"]+)"(?:,\s*([^)]*?))?\s*\)', text, re.M)
if len(rows) < 50:
    sys.exit("config.h: only %d settings found" % len(rows))
out = []
for kind, name, path, default in rows:
    if kind == "IP":
        continue
    default = default.strip()
    if kind == "B":
        value = default
    elif kind == "S":
        value = default
    elif default in consts:
        value = str(consts[default])
    else:
        value = str(int(default, 0))
    out.append('\t{ "%s", %s },' % (path, value))
print("return {\n" + "\n".join(out) + "\n}")
PY
cd "$T" && "$LUAJIT" "$HOST/config-defaults.lua" "$REPO" "$T/cpp.lua"
