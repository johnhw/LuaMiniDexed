#!/usr/bin/env python3
#
# ANSI art (.ans) as PNG pictures, drawn as the HDMI screen would draw them:
# tools/ansi2lua.py's interpreter, the screen's own font (10x18, from
# src/core/consolefont.cpp) and its 16 colours (src/core/screenconsole.cpp).
# Each file's size in character cells is listed:
#
#   size   the cells the file writes (the last row, the furthest column),
#          spaces included
#   ink    the box round the cells that show something (a glyph other than
#          a space, or a background other than black), and where it starts
#
# Needs no PIL: the PNG is written with zlib.
#
# Usage: tools/ans2png.py FILE.ans... [-o DIR] [--scale N] [--cp437]
#                         [--width N] [--grid]
#   -o DIR    where the PNGs go (default: beside each file)
#   --scale   pixels per font pixel (default 1)
#   --cp437   the files are code page 437 bytes (default: UTF-8, as from a
#             modern terminal or a web font generator)
#   --width   the line width before wrapping (default 2000: no wrap)
#   --grid    a faint line every 10 cells, to count by
#   --no-png  only list the sizes
#   --sheet F also one PNG of them all, each under its name and size, on a
#             width of the screen's (192 cells: 1920 pixels) or the widest

import argparse
import os
import re
import struct
import sys
import zlib

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import ansi2lua                  # noqa: E402

ROOT = os.path.dirname(HERE)


def load_font():
    """(w, h, glyphs): glyphs[byte] a list of h row bitmasks, MSB leftmost"""
    text = open(os.path.join(ROOT, "src/core/consolefont.cpp")).read()
    w, h = map(int, re.search(r"\{\s*(\d+),\s*(\d+),\s*// width, height", text).groups())
    rows = re.findall(r"\{\s*(0x[0-9A-Fa-f]+(?:,\s*0x[0-9A-Fa-f]+)*)\s*\},", text)
    glyphs = [[int(v, 16) for v in r.split(",")] for r in rows]
    assert len(glyphs) == 256 and all(len(g) == h for g in glyphs), "font not understood"
    return w, h, glyphs


def load_palette():
    text = open(os.path.join(ROOT, "src/core/screenconsole.cpp")).read()
    first16 = re.findall(r"0x([0-9A-Fa-f]{6})", text)[:16]
    pal = [tuple(bytes.fromhex(c)) for c in first16]
    return pal + [ansi2lua.xterm(i) for i in range(16, 256)]


class Tracking(ansi2lua.Screen):
    """Screen that also notes the furthest column written"""
    def __init__(self, *a):
        super().__init__(*a)
        self.max_x = -1

    def put(self, byte):
        self.max_x = max(self.max_x, self.x)
        super().put(byte)


def interpret(data, width, utf8):
    data, sauce = ansi2lua.strip_sauce(data)
    if utf8:
        data = ansi2lua.utf8_to_cp437(data)
    s = Tracking(width, sauce.ice)
    s.feed(data)
    rows = s.picture()
    w = s.max_x + 1
    return [r[:w] for r in rows], w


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


def png(path, w, h, pixels):
    """pixels: rows of bytes, RGB"""
    raw = b"".join(b"\x00" + bytes(r) for r in pixels)

    def chunk(kind, body):
        return (struct.pack(">I", len(body)) + kind + body
                + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 9)))
        f.write(chunk(b"IEND", b""))


def render(rows, w, font, pal, scale, grid):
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
    ap.add_argument("--cp437", action="store_true")
    ap.add_argument("--width", type=int, default=2000)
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
        rows, w = interpret(open(f, "rb").read(), a.width, not a.cp437)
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
        png(out, *render(rows, w, font, pal, a.scale, a.grid))
    if a.sheet:
        png(a.sheet, *render(contact(sheet), None, font, pal, a.scale, a.grid))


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
