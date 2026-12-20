#!/usr/bin/env python3
#
# pngfile.py: PNG pictures written with zlib alone (no PIL), for
# tools/ans2png.py and qemu/screenshot.sh; and, as a command, a PPM (QEMU's
# screendump) as a PNG, whole or a part of it.
#
#   write(path, w, h, rows)   rows: h byte strings of w RGB pixels each
#   read_ppm(path)            (w, h, pixels): a binary PPM (P6, maxval 255)
#
# Usage: tools/pngfile.py IN.ppm OUT.png [X,Y,W,H]
#   X,Y,W,H   only this part (pixels); it must lie inside the picture

import struct
import sys
import zlib


def write(path, w, h, rows):
    raw = b"".join(b"\x00" + bytes(r) for r in rows)

    def chunk(kind, body):
        return (struct.pack(">I", len(body)) + kind + body
                + struct.pack(">I", zlib.crc32(kind + body) & 0xFFFFFFFF))
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 6)))
        f.write(chunk(b"IEND", b""))


def read_ppm(path):
    data = open(path, "rb").read()
    fields, at = [], 0
    while len(fields) < 4:          # P6, width, height, maxval (comments skipped)
        while data[at:at + 1].isspace():
            at += 1
        if data[at:at + 1] == b"#":
            at = data.index(b"\n", at)
            continue
        end = at
        while end < len(data) and not data[end:end + 1].isspace():
            end += 1
        fields.append(data[at:end])
        at = end
    at += 1                         # (one whitespace byte after maxval)
    if fields[0] != b"P6" or fields[3] != b"255":
        raise ValueError("%s: not a binary PPM of 8-bit colours" % path)
    w, h = int(fields[1]), int(fields[2])
    return w, h, data[at:at + w * h * 3]


def main():
    if len(sys.argv) not in (3, 4):
        sys.exit("usage: pngfile.py IN.ppm OUT.png [X,Y,W,H]")
    w, h, px = read_ppm(sys.argv[1])
    x0, y0, cw, ch = 0, 0, w, h
    if len(sys.argv) == 4 and sys.argv[3]:
        try:
            x0, y0, cw, ch = map(int, sys.argv[3].split(","))
        except ValueError:
            sys.exit("pngfile: the part is X,Y,W,H (pixels): " + sys.argv[3])
        if x0 < 0 or y0 < 0 or cw < 1 or ch < 1 or x0 + cw > w or y0 + ch > h:
            sys.exit("pngfile: %d,%d,%d,%d is not inside the picture (%dx%d)" % (x0, y0, cw, ch, w, h))
    rows = [px[((y0 + y) * w + x0) * 3:((y0 + y) * w + x0 + cw) * 3] for y in range(ch)]
    write(sys.argv[2], cw, ch, rows)
    print("%s (%dx%d)" % (sys.argv[2], cw, ch))


if __name__ == "__main__":
    main()
