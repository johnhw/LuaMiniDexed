#!/usr/bin/env python3
#
# Converts a minidexed.ini into a minidexed.lua with the same settings
# (see src/lua/config.lua): comments are kept, booleans become true/false,
# numbers stay numbers and text and IP addresses become strings. The
# types come from config.lua's settings table.
#
# usage: ini2lua.py [minidexed.ini [minidexed.lua]]   (default: stdin, stdout)

import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG_LUA = os.path.join(HERE, "..", "src", "lua", "config.lua")


def setting_types():
    types = {}
    with open(CONFIG_LUA, encoding="utf-8") as f:
        for name, kind in re.findall(r'\{\s*"(\w+)",\s*"(\w+)"', f.read()):
            types[name] = kind
    return types


def is_number(text):
    return re.fullmatch(r"(0[xX][0-9a-fA-F]+|\d+)", text) is not None


def lua_string(text):
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def value(name, text, types):
    kind = types.get(name)
    if kind == "bool" and is_number(text):
        return "true" if int(text, 0) != 0 else "false"
    if kind in (None, "number") and is_number(text):
        return text
    return lua_string(text)


def convert(lines, types):
    out = []
    for raw in lines:
        line = raw.rstrip("\r\n")
        stripped = line.strip()
        m = re.fullmatch(r"(#\s*)?([A-Za-z_]\w*)\s*=(.*)", stripped)
        if m:
            name, text = m.group(2), m.group(3).strip()
            # "Key=value ; note" or "# note" after a value
            note = ""
            c = re.search(r"\s+[;#]\s*(.*)$", text)
            if c:
                note, text = "  -- " + c.group(1), text[:c.start()]
            assignment = "%s = %s%s" % (name, value(name, text, types), note)
            out.append(("-- " + assignment) if m.group(1) else assignment)
        elif stripped.startswith("#"):
            out.append("--" + stripped[1:])
        elif stripped.startswith("["):
            out.append("-- " + stripped)
        else:
            out.append(stripped)
    return "\n".join(out).rstrip("\n") + "\n"


def main():
    src = open(sys.argv[1], encoding="latin-1") if len(sys.argv) > 1 else sys.stdin
    text = convert(src.readlines(), setting_types())
    header = "-- minidexed.lua: the settings (see src/lua/config.lua), converted from the ini\n\n"
    if len(sys.argv) > 2:
        with open(sys.argv[2], "w", encoding="latin-1") as f:
            f.write(header + text)
    else:
        sys.stdout.write(header + text)


if __name__ == "__main__":
    main()
