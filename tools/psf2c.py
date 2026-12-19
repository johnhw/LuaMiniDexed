#!/usr/bin/env python3
#
# The HDMI console's font (notes/hdmi.md §3.7) from a PSF console font: all
# 256 characters of code page 437 in their DOS places, as a C++ array
# (src/core/consolefont.cpp). The PSF's Unicode table says which glyph is
# which character. A line, block or shade character the font lacks is drawn
# from rules (its arms, or a dither); any other is a dim hollow box, and the
# tool lists them.
#
# Usage: tools/psf2c.py FONT.psf[.gz]... OUT.cpp [--name TEXT]
#        tools/psf2c.py --lua src/lua/cp437.lua src/core/cp437.h
#   e.g. tools/psf2c.py /usr/share/consolefonts/Uni{2,3}-Terminus18x10.psf.gz \
#        src/core/consolefont.cpp --name "Terminus Font 10x18"
# With several fonts (of one size), a character comes from the first that
# has it (or a look-alike, ALIKE below).
# --name: the font's origin, for the file's header (its licence goes with
# it: see the header written)
# --lua: instead, the code page as tables, which need no font: for
# screen.lua (each byte's Unicode character, and the line characters'
# arms) and for the console's C++ (each byte's Unicode character: the log's
# UTF-8 into cells)

import argparse
import gzip
import struct
import sys

# Code page 437: the Unicode character of each byte (0x00 blank; 0x01-0x1F
# and 0x7F the PC's symbols, not control characters)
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


# Characters a font may have under another code point
ALIKE = {0x2665: [0x2764], 0x25BA: [0x25B6], 0x25C4: [0x25C0], 0x25CB: [0x25EF, 0x26AA],
         0x25D8: [0x25D9], 0x266B: [0x266C], 0x25AC: [0x2582]}


def read_psf(path):
    data = open(path, "rb").read()
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    if data[:4] == b"\x72\xb5\x4a\x86":                       # PSF2
        _, _, size, flags, count, charsize, height, width = struct.unpack("<8I", data[:32])
        glyphs = [data[size + i * charsize: size + (i + 1) * charsize] for i in range(count)]
        table = data[size + count * charsize:] if flags & 1 else b""
        uni = {}
        for i, entry in enumerate(table.split(b"\xff")[:count]):
            for seq in entry.split(b"\xfe")[:1]:               # single characters only
                for ch in seq.decode("utf-8", "replace"):
                    uni.setdefault(ord(ch), i)
        return width, height, glyphs, uni
    if data[:2] == b"\x36\x04":                                # PSF1
        mode, charsize = data[2], data[3]
        count = 512 if mode & 1 else 256
        glyphs = [data[4 + i * charsize: 4 + (i + 1) * charsize] for i in range(count)]
        uni = {}
        if mode & 2:
            t = data[4 + count * charsize:]
            words = struct.unpack("<%dH" % (len(t) // 2), t)
            i, seq = 0, False
            for w in words:
                if w == 0xFFFF:
                    i, seq = i + 1, False
                elif w == 0xFFFE:
                    seq = True
                elif not seq:
                    uni.setdefault(w, i)
        return 8, charsize, glyphs, uni
    sys.exit("psf2c: not a PSF font: " + path)


def rows_of(glyph, width, height):
    """The glyph as rows of booleans."""
    stride = (width + 7) // 8
    out = []
    for y in range(height):
        bits = int.from_bytes(glyph[y * stride:(y + 1) * stride], "big")
        out.append([bool(bits >> (stride * 8 - 1 - x) & 1) for x in range(width)])
    return out


def ruled(cp, width, height):
    """A line, block or shade character drawn from rules, or None."""
    g = [[False] * width for _ in range(height)]
    cx, cy = width // 2 - 1, height // 2 - 1        # a 2-pixel line's first pixel

    def fill(x0, x1, y0, y1):
        for y in range(max(0, y0), min(height, y1)):
            for x in range(max(0, x0), min(width, x1)):
                g[y][x] = True

    if cp in ARMS:
        up, down, left, right = ARMS[cp]
        for kind, (x0, x1, y0, y1) in (
                (up, (cx, cx + 2, 0, cy + 2)), (down, (cx, cx + 2, cy, height)),
                (left, (0, cx + 2, cy, cy + 2)), (right, (cx, width, cy, cy + 2))):
            if kind == 1:
                fill(x0, x1, y0, y1)
            elif kind == 2:                             # two lines, 2 apart
                if x1 - x0 == 2:                        # vertical
                    fill(x0 - 2, x0, y0, y1); fill(x1, x1 + 2, y0, y1)
                else:
                    fill(x0, x1, y0 - 2, y0); fill(x0, x1, y1, y1 + 2)
        return g
    if cp == 0x2588: fill(0, width, 0, height); return g
    if cp == 0x2580: fill(0, width, 0, height // 2); return g
    if cp == 0x2584: fill(0, width, height // 2, height); return g
    if cp == 0x258C: fill(0, width // 2, 0, height); return g
    if cp == 0x2590: fill(width // 2, width, 0, height); return g
    shade = {0x2591: 1, 0x2592: 2, 0x2593: 3}.get(cp)
    if shade:
        for y in range(height):
            for x in range(width):
                on = (x + y) % 2 == 0 if shade == 2 else (x % 2 == 0 and y % 2 == 0)
                g[y][x] = (not on) if shade == 3 else on
        return g
    return None


def placeholder(width, height):
    g = [[False] * width for _ in range(height)]
    x0, x1, y0, y1 = 2, width - 3, height // 4, height - height // 4
    for x in range(x0, x1 + 1):
        g[y0][x] = g[y1][x] = True
    for y in range(y0, y1 + 1):
        g[y][x0] = g[y][x1] = True
    return g


def main():
    p = argparse.ArgumentParser()
    p.add_argument("fonts", nargs="+")
    p.add_argument("--name", default="")
    a = p.parse_args()
    if len(a.fonts) < 2:
        sys.exit("psf2c: FONT... OUT.cpp")
    a.out = a.fonts.pop()
    fonts = [read_psf(f) for f in a.fonts]
    width, height = fonts[0][0], fonts[0][1]
    if any((f[0], f[1]) != (width, height) for f in fonts):
        sys.exit("psf2c: the fonts are not all one size")

    def lookup(cp):
        for c in [cp] + ALIKE.get(cp, []):
            for _, _, glyphs, uni in fonts:
                if c in uni:
                    return glyphs[uni[c]]
        return None
    if width > 16:
        sys.exit("psf2c: at most 16 pixels wide")
    ruled_list, missing = [], []
    table = []
    for byte, cp in enumerate(CP437):
        if cp == 0:
            g = [[False] * width for _ in range(height)]
        elif lookup(cp) is not None:
            g = rows_of(lookup(cp), width, height)
        else:
            g = ruled(cp, width, height)
            if g is not None:
                ruled_list.append(byte)
            else:
                g = placeholder(width, height)
                missing.append(byte)
        table.append(g)
    # the line glyphs must reach the cell's edges, or frames have gaps
    gaps = []
    for byte, cp in enumerate(CP437):
        if cp in ARMS:
            up, down, left, right = ARMS[cp]
            g = table[byte]
            if (up and not any(g[0])) or (down and not any(g[-1])) or \
               (left and not any(r[0] for r in g)) or (right and not any(r[-1] for r in g)):
                gaps.append(byte)
    # a double line drawn as its single one (a font that maps one onto the
    # other: Uni2-Terminus does): frames would not show their style
    by_arms = {ARMS[cp]: byte for byte, cp in enumerate(CP437) if cp in ARMS}
    single = []
    for arms, byte in by_arms.items():
        plain = by_arms.get(tuple(min(a, 1) for a in arms))
        if 2 in arms and plain is not None and table[byte] == table[plain]:
            single.append(byte)
    out = []
    out.append("// consolefont.cpp: the HDMI console's font (notes/hdmi.md §3.7), all 256")
    out.append("// characters of code page 437 in their places, %dx%d pixels." % (width, height))
    out.append("// Made by tools/psf2c.py from %s; do not edit." % ", ".join(f.split("/")[-1] for f in a.fonts))
    if a.name:
        out.append("//")
        out.append("// The glyphs are derived from %s." % a.name)
        out.append("// Terminus Font is")
        out.append("// Copyright (c) 2010 Dimitar Toshkov Zhekov, with Reserved Font Name")
        out.append("// \"Terminus Font\", and licensed under the SIL Open Font License, Version")
        out.append("// 1.1 (src/core/consolefont-OFL.txt). This derived font is not named")
        out.append("// Terminus Font.")
    out.append("// Drawn from rules (the font lacks them): %s." %
               (" ".join("%02X" % b for b in ruled_list) or "none"))
    out.append("// Missing (drawn as a hollow box): %s." % (" ".join("%02X" % b for b in missing) or "none"))
    out.append("")
    out.append('#include "consolefont.h"')
    out.append("")
    out.append("const TConsoleFont ConsoleFont =")
    out.append("{")
    out.append("\t%d, %d,\t// width, height" % (width, height))
    out.append("\t{")
    for byte, g in enumerate(table):
        words = ", ".join("0x%04X" % sum(1 << (15 - x) for x in range(width) if r[x]) for r in g)
        out.append("\t\t{ %s },\t// %02X" % (words, byte))
    out.append("\t}")
    out.append("};")
    open(a.out, "w").write("\n".join(out) + "\n")
    print("psf2c: %dx%d, %d glyphs from the font, %d drawn from rules, %d missing (a box)%s" %
          (width, height, 256 - len(ruled_list) - len(missing), len(ruled_list), len(missing),
           (": " + " ".join("%02X" % b for b in missing)) if missing else ""))
    if single:
        print("psf2c: warning: double lines drawn as single ones (put a font with its own first): " +
              " ".join("%02X" % b for b in sorted(single)))
    if gaps:
        print("psf2c: warning: line glyphs not reaching their edges: " +
              " ".join("%02X" % b for b in gaps))


def write_lua(path):
    out = ["-- cp437.lua: code page 437 for the HDMI console (screen.lua, notes/hdmi.md",
           "-- §4.1). Made by tools/psf2c.py --lua; do not edit.",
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
           "// (core/screenconsole.cpp). Made by tools/psf2c.py --lua; do not edit.",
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


if __name__ == "__main__":          # (tools/ansi2lua.py imports CP437)
    if len(sys.argv) == 4 and sys.argv[1] == "--lua":
        write_lua(sys.argv[2])
        write_h(sys.argv[3])
    else:
        main()
