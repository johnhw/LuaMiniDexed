#!/usr/bin/env python3
#
# ANSI art (.ans) as PNG pictures, drawn as the HDMI screen would draw them:
# read as tools/ansi2lua.py reads it (the same picture it would write), in
# the screen's own font (src/core/consolefont.h and .cpp) and its 16
# colours (src/core/screenconsole.cpp). Each file's size in character
# cells is listed:
#
#   size   the picture's, as ansi2lua.py writes it (the furthest column
#          written, the last row), spaces included
#   ink    the box round the cells that show something (a glyph other than
#          a space, or a background other than black), and where it starts
#
# Needs no PIL: the PNG is written by tools/pngfile.py.
#
# Usage: tools/ans2png.py FILE.ans... [-o DIR] [--scale N] [--utf8]
#                         [--width N] [--ice|--no-ice] [--grid] [--no-png]
#                         [--sheet FILE]
#   -o DIR    where the PNGs go (default: beside each file)
#   --scale   pixels per font pixel (default 1)
#   --utf8, --width, --ice, --no-ice   as tools/ansi2lua.py has them (code
#             page 437 bytes unless --utf8; the wrap at the SAUCE's width,
#             else 80)
#   --grid    a faint line every 10 cells, to count by
#   --no-png  only list the sizes
#   --sheet F also one PNG of them all, each under its name and size, on a
#             width of the screen's (192 cells: 1920 pixels) or the widest

import argparse
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ansi2lua                  # noqa: E402
import pngfile                   # noqa: E402

ROOT = os.path.dirname(HERE)


def load_font():
    """(w, h, glyphs): glyphs[byte] a list of h row bitmasks, MSB leftmost"""
    head = open(os.path.join(ROOT, "src/core/consolefont.h"), encoding="utf-8").read()
    w = int(re.search(r"ConsoleFontWidth\s*=\s*(\d+)", head).group(1))
    h = int(re.search(r"ConsoleFontHeight\s*=\s*(\d+)", head).group(1))
    text = open(os.path.join(ROOT, "src/core/consolefont.cpp"), encoding="utf-8").read()
    rows = re.findall(r"\{\s*(0x[0-9A-Fa-f]+(?:,\s*0x[0-9A-Fa-f]+)*)\s*\},", text)
    glyphs = [[int(v, 16) for v in r.split(",")] for r in rows]
    assert len(glyphs) == 256 and all(len(g) == h for g in glyphs), "font not understood"
    return w, h, glyphs


def load_palette():
    text = open(os.path.join(ROOT, "src/core/screenconsole.cpp")).read()
    first16 = re.findall(r"0x([0-9A-Fa-f]{6})", text)[:16]
    pal = [tuple(bytes.fromhex(c)) for c in first16]
    return pal + [ansi2lua.xterm(i) for i in range(16, 256)]


def ink_box(rows):
    """(x0, y0, x1, y1) inclusive, or None"""
    xs, ys = [], []
    for y, row in enumerate(rows):
        for x, (ch, attr) in enumerate(row):
            if ch not in (0x00, 0x20, 0xFF) or (attr >> 8) != 0:
                xs.append(x)
                ys.append(y)
    if not xs:
        return None
    return min(xs), min(ys), max(xs), max(ys)


def render(rows, font, pal, scale, grid):
    """(w, h, pixel rows) for pngfile.write"""
    fw, fh, glyphs = font
    out = []
    for cy, row in enumerate(rows):
        for gy in range(fh):
            line = bytearray()
            for cx, (ch, attr) in enumerate(row):
                fg, bg = pal[attr & 0xFF], pal[attr >> 8]
                bits = glyphs[ch][gy]
                for gx in range(fw):
                    c = fg if bits & (0x8000 >> gx) else bg
                    if grid and (gx == 0 and cx % 10 == 0 or gy == 0 and cy % 10 == 0) and c == bg:
                        c = (40, 40, 60)
                    line += bytes(c) * scale
            for _ in range(scale):
                out.append(line)
    return len(rows[0]) * fw * scale, len(rows) * fh * scale, out


def main():
    ap = argparse.ArgumentParser(description="ANSI art as PNG, in the HDMI screen font; sizes in cells")
    ap.add_argument("files", nargs="+")
    ap.add_argument("-o", dest="outdir")
    ap.add_argument("--scale", type=int, default=1)
    ap.add_argument("--utf8", action="store_true")
    ap.add_argument("--width", type=int)
    g = ap.add_mutually_exclusive_group()
    g.add_argument("--ice", dest="ice", action="store_true", default=None)
    g.add_argument("--no-ice", dest="ice", action="store_false")
    ap.add_argument("--grid", action="store_true")
    ap.add_argument("--no-png", action="store_true")
    ap.add_argument("--sheet")
    a = ap.parse_args()

    font, pal = load_font(), load_palette()
    if a.outdir:
        os.makedirs(a.outdir, exist_ok=True)
    sheet = []
    print(f"{'file':40} {'size':>9} {'ink':>9}  ink at")
    for f in a.files:
        rows, w, _ = ansi2lua.convert(open(f, "rb").read(), a.width, a.ice, a.utf8)
        box = ink_box(rows)
        size = f"{w}x{len(rows)}"
        if box:
            ink = f"{box[2] - box[0] + 1}x{box[3] - box[1] + 1}"
            at = f"{box[0]},{box[1]}"
        else:
            ink, at = "-", "-"
        print(f"{os.path.basename(f):40} {size:>9} {ink:>9}  {at}")
        if a.sheet and rows:
            sheet.append((f"{os.path.basename(f)}  {size}", rows))
        if a.no_png or not rows or w <= 0:
            continue
        base = os.path.splitext(os.path.basename(f))[0] + ".png"
        out = os.path.join(a.outdir or os.path.dirname(f) or ".", base)
        pngfile.write(out, *render(rows, font, pal, a.scale, a.grid))
    if a.sheet:
        pngfile.write(a.sheet, *render(contact(sheet), font, pal, a.scale, a.grid))


def contact(items):
    """All the pictures in one: each under a label line, a blank line after"""
    w = max([192] + [len(r[0]) for _, r in items])
    blank = [[0x20, 0x07]] * w
    out = []
    for label, rows in items:
        text = label.encode("cp437", "replace")[:w]
        out.append([[c, 0x0B] for c in text] + blank[len(text):])
        out.extend(r + blank[len(r):] for r in rows)
        out.append(blank)
    return out


if __name__ == "__main__":
    main()
