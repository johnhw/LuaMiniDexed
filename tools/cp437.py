#!/usr/bin/env python3
#
# cp437.py: code page 437, the PC's character set, which the HDMI screen
# draws: each byte's Unicode character, and the line characters' arms. Used
# by tools/psf2c.py (the font) and tools/ansi2lua.py. Run, it writes them
# as tables, for screen.lua (each byte's character, and the arms) and for
# the console's C++ (each byte's character: the log's UTF-8 into cells).
#
# Usage: tools/cp437.py src/lua/cp437.lua src/core/cp437.h

import sys

# The Unicode character of each byte (0x00 blank; 0x01-0x1F and 0x7F the
# PC's symbols, not control characters)
LOW = [0x0000, 0x263A, 0x263B, 0x2665, 0x2666, 0x2663, 0x2660, 0x2022,
       0x25D8, 0x25CB, 0x25D9, 0x2642, 0x2640, 0x266A, 0x266B, 0x263C,
       0x25BA, 0x25C4, 0x2195, 0x203C, 0x00B6, 0x00A7, 0x25AC, 0x21A8,
       0x2191, 0x2193, 0x2192, 0x2190, 0x221F, 0x2194, 0x25B2, 0x25BC]
CP437 = LOW + list(range(0x20, 0x7F)) + [0x2302] + \
    [ord(c) for c in bytes(range(0x80, 0x100)).decode("cp437")]
assert len(CP437) == 256

# The line characters as arms (up, down, left, right): 0 none, 1 single,
# 2 double
ARMS = {
    0x2500: (0, 0, 1, 1), 0x2502: (1, 1, 0, 0), 0x250C: (0, 1, 0, 1), 0x2510: (0, 1, 1, 0),
    0x2514: (1, 0, 0, 1), 0x2518: (1, 0, 1, 0), 0x251C: (1, 1, 0, 1), 0x2524: (1, 1, 1, 0),
    0x252C: (0, 1, 1, 1), 0x2534: (1, 0, 1, 1), 0x253C: (1, 1, 1, 1),
    0x2550: (0, 0, 2, 2), 0x2551: (2, 2, 0, 0), 0x2552: (0, 1, 0, 2), 0x2553: (0, 2, 0, 1),
    0x2554: (0, 2, 0, 2), 0x2555: (0, 1, 2, 0), 0x2556: (0, 2, 1, 0), 0x2557: (0, 2, 2, 0),
    0x2558: (1, 0, 0, 2), 0x2559: (2, 0, 0, 1), 0x255A: (2, 0, 0, 2), 0x255B: (1, 0, 2, 0),
    0x255C: (2, 0, 1, 0), 0x255D: (2, 0, 2, 0), 0x255E: (1, 1, 0, 2), 0x255F: (2, 2, 0, 1),
    0x2560: (2, 2, 0, 2), 0x2561: (1, 1, 2, 0), 0x2562: (2, 2, 1, 0), 0x2563: (2, 2, 2, 0),
    0x2564: (0, 1, 2, 2), 0x2565: (0, 2, 1, 1), 0x2566: (0, 2, 2, 2), 0x2567: (1, 0, 2, 2),
    0x2568: (2, 0, 1, 1), 0x2569: (2, 0, 2, 2), 0x256A: (1, 1, 2, 2), 0x256B: (2, 2, 1, 1),
    0x256C: (2, 2, 2, 2),
}


def write_lua(path):
    out = ["-- cp437.lua: code page 437 for the HDMI console (screen.lua, notes/hdmi.md",
           "-- §4.1). Made by tools/cp437.py; do not edit.",
           "return {",
           "  -- the Unicode character of each byte, 0x00 to 0xFF (0x00 blank;",
           "  -- 0x01-0x1F and 0x7F the PC's symbols)",
           "  chars = {"]
    for i in range(0, 256, 8):
        out.append("    " + " ".join("0x%04X," % c for c in CP437[i:i + 8]) + "  -- %02X" % i)
    out.append("  },")
    out.append("  -- the line characters' arms: up, down, left, right (0 none, 1 single,")
    out.append("  -- 2 double)")
    out.append("  arms = {")
    for byte, cp in enumerate(CP437):
        if cp in ARMS:
            out.append("    [0x%02X] = { %d, %d, %d, %d }," % ((byte,) + ARMS[cp]))
    out.append("  },")
    out.append("}")
    open(path, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")


def write_h(path):
    out = ["// cp437.h: code page 437, the Unicode character of each byte (0x00 blank;",
           "// 0x01-0x1F and 0x7F the PC's symbols), for the HDMI console",
           "// (core/screenconsole.cpp). Made by tools/cp437.py; do not edit.",
           "// Part of MiniDexed (GNU GPL 3 or later); the table is code page 437's",
           "// Unicode mapping, as published by the Unicode Consortium.",
           "",
           "#ifndef _cp437_h",
           "#define _cp437_h",
           "",
           "static const unsigned short CP437Unicode[256] =",
           "{"]
    for i in range(0, 256, 8):
        out.append("\t" + " ".join("0x%04X," % c for c in CP437[i:i + 8]) + "\t// %02X" % i)
    out += ["};", "", "#endif"]
    open(path, "w", encoding="utf-8", newline="\n").write("\n".join(out) + "\n")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit("usage: tools/cp437.py OUT.lua OUT.h")
    write_lua(sys.argv[1])
    write_h(sys.argv[2])
