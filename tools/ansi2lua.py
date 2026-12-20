#!/usr/bin/env python3
#
# ANSI art (.ans) as a picture for the HDMI screen (notes/hdmi.md §4.3): a Lua
# data file of rows of cells, each row its characters (code page 437 bytes)
# and its attributes, which screen.blit draws and screen.picture loads:
#
#   return {
#     w = 80, h = 25, title = "...", author = "...",
#     colours = 256,            -- only if it uses more than the 16
#     rows = { { "chars", "attrs" }, ... },
#   }
#
# attrs: a byte a cell, fg + 16 * bg, when every colour is one of the 16;
# else (colours = 256) two a cell, fg then bg, palette places 0-255.
#
# There is no ANSI interpreter on the Pi; this is it. It reads:
#   - code page 437 bytes, drawn as they are (the font has all 256; bytes
#     below 0x20 are the PC's symbols, but for the controls below);
#   - CR, LF (a new line, at column 0), TAB (to the next multiple of 8),
#     SUB (0x1A: the end of the picture);
#   - ESC [ ... : m (colours: 0, 1 bold = bright fg, 5 blink, 7 reverse, 22,
#     25, 27, 30-37, 39, 40-47, 49, 90-97, 100-107; 38/48 ;5;n, and ;2;r;g;b
#     as the nearest of xterm's 16-255), A B C D (cursor moves), H and f (place),
#     s and u (save, restore the place), J (2J: clear), K (erase to the end
#     of the line); others are skipped;
#   - the wrap at the width: a character in the last column takes the
#     cursor to the next line (as ansilove does);
#   - the SAUCE record (and its comments) at the end: stripped; its width
#     (TInfo1) and its iCE flag are used unless given here.
# Blink is not drawn: it is ignored, or with iCE colours (--ice, or the
# SAUCE's flag) it makes the background bright, as art packs expect.
# --utf8 reads a UTF-8 file (from a modern terminal) instead, its characters
# mapped back to code page 437 ('?' for one it lacks).
#
# Cells never written are blank, white on black; the picture is as wide as
# its furthest column written (a character, or K's erasing) and as tall as
# its last row with a cell written.
#
# Usage: tools/ansi2lua.py IN.ans [-o OUT.lua] [--width N] [--ice|--no-ice]
#                          [--utf8]
#   (no -o: OUT is IN with .lua for .ans)

import argparse
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from cp437 import CP437         # noqa: E402  (each byte's Unicode character)

TO_BYTE = {}
for _b, _u in enumerate(CP437):
    if _b >= 0x20 and _u not in TO_BYTE:
        TO_BYTE[_u] = _b
for _b, _u in enumerate(CP437[:0x20]):
    TO_BYTE.setdefault(_u, _b)


class Sauce:
    def __init__(self):
        self.title = self.author = ""
        self.width = None
        self.ice = False


def strip_sauce(data):
    """The picture's bytes without its SAUCE record and comments, and the
    record's fields"""
    sauce = Sauce()
    if len(data) >= 128 and data[-128:-121] == b"SAUCE00":
        rec = data[-128:]
        sauce.title = rec[7:42].decode("cp437").rstrip(" \0")
        sauce.author = rec[42:62].decode("cp437").rstrip(" \0")
        data_type, tinfo1 = rec[94], int.from_bytes(rec[96:98], "little")
        comments, flags = rec[104], rec[105]
        if data_type == 1 and tinfo1 > 0:       # a character file: its width
            sauce.width = tinfo1
        sauce.ice = bool(flags & 1)
        data = data[:-128]
        if comments and len(data) >= 5 + 64 * comments and \
           data[-(5 + 64 * comments):][:5] == b"COMNT":
            data = data[:-(5 + 64 * comments)]
    end = data.find(b"\x1a")
    if end >= 0:
        data = data[:end]
    return data, sauce


def utf8_to_cp437(data):
    """A list of bytes; a character that is one of the PC's symbols below
    0x20 (→, ♪) is 0x100 + its byte, so that it is drawn, not taken for a
    control (♪ is CR's place)"""
    out = []
    for ch in data.decode("utf-8", errors="replace"):
        u = ord(ch)
        if u < 0x80:
            out.append(u)
        else:
            b = TO_BYTE.get(u, ord("?"))
            out.append(b + 0x100 if b < 0x20 else b)
    return out


class Screen:
    def __init__(self, width, ice):
        self.w, self.ice = width, ice
        self.rows = {}
        self.used = 0                   # the columns written: the furthest + 1
        self.x = self.y = 0
        self.saved = (0, 0)
        self.reset()

    def reset(self):
        self.fg, self.bg, self.bold, self.blink, self.reverse = 7, 0, False, False, False

    def attr(self):
        """fg | bg << 8 (bold and iCE blink brighten the first 8 only)"""
        fg = self.fg | 8 if self.bold and self.fg < 8 else self.fg
        bg = self.bg | 8 if self.blink and self.ice and self.bg < 8 else self.bg
        if self.reverse:
            fg, bg = bg, fg
        return fg | bg << 8

    def row(self, y):
        if y not in self.rows:
            self.rows[y] = [[0x20, 0x0007] for _ in range(self.w)]
        return self.rows[y]

    def put(self, byte):
        self.row(self.y)[self.x] = [byte, self.attr()]
        self.used = max(self.used, self.x + 1)
        self.x += 1
        if self.x >= self.w:
            self.x, self.y = 0, self.y + 1

    def sgr(self, params):
        params = params or [0]
        i = 0
        while i < len(params):
            p = params[i]
            if p == 0:
                self.reset()
            elif p == 1:
                self.bold = True
            elif p == 5:
                self.blink = True
            elif p == 7:
                self.reverse = True
            elif p == 22:
                self.bold = False
            elif p == 25:
                self.blink = False
            elif p == 27:
                self.reverse = False
            elif 30 <= p <= 37:
                self.fg = p - 30
            elif p == 39:
                self.fg = 7
            elif 40 <= p <= 47:
                self.bg = p - 40
            elif p == 49:
                self.bg = 0
            elif 90 <= p <= 97:
                self.fg, self.bold = p - 90 + 8, False
            elif 100 <= p <= 107:
                self.bg = p - 100 + 8
            elif p in (38, 48):             # 256 colours, or RGB as the nearest
                n = None
                if i + 2 < len(params) and params[i + 1] == 5:
                    n = params[i + 2] if params[i + 2] < 256 else None
                    i += 2
                elif i + 4 < len(params) and params[i + 1] == 2:
                    n = nearest(*params[i + 2:i + 5])
                    i += 4
                if n is not None:
                    if p == 38:
                        self.fg, self.bold = n, False
                    else:
                        self.bg = n
            i += 1
        # (a bright fg given as 90-97 keeps its brightness: bold adds none)

    def csi(self, private, params, final):
        n = params[0] if params and params[0] else 1
        if private:
            return                          # ?7h and the like
        if final == "m":
            self.sgr(params)
        elif final == "A":
            self.y = max(0, self.y - n)
        elif final == "B":
            self.y += n
        elif final == "C":
            self.x = min(self.w - 1, self.x + n)
        elif final == "D":
            self.x = max(0, self.x - n)
        elif final in "Hf":
            row = params[0] if len(params) > 0 and params[0] else 1
            col = params[1] if len(params) > 1 and params[1] else 1
            self.y, self.x = row - 1, min(self.w - 1, col - 1)
        elif final == "s":
            self.saved = (self.x, self.y)
        elif final == "u":
            self.x, self.y = self.saved
        elif final == "J":
            if params and params[0] == 2:
                self.rows = {}
                self.used = 0
                self.x = self.y = 0
        elif final == "K":
            r = self.row(self.y)
            for x in range(self.x, self.w):
                r[x] = [0x20, self.attr()]
            self.used = self.w

    def feed(self, data):
        i, n = 0, len(data)
        while i < n:
            c = data[i]
            if c == 0x1B and i + 1 < n and data[i + 1] == 0x5B:     # ESC [
                j = i + 2
                private = j < n and data[j] in b"?=<>"
                if private:
                    j += 1
                start = j
                while j < n and (0x30 <= data[j] <= 0x3F):
                    j += 1
                if j >= n:
                    break
                text = bytes(data[start:j]).decode("ascii", errors="replace")
                params = [int(p) if p.isdigit() else 0 for p in text.split(";")] if text else []
                self.csi(private, params, chr(data[j]))
                i = j + 1
                continue
            if c == 0x1B:
                i += 2                      # ESC and one byte: skipped
                continue
            if c >= 0x100:
                self.put(c - 0x100)         # (a symbol from UTF-8)
            elif c == 0x0D:
                self.x = 0
            elif c == 0x0A:
                self.x, self.y = 0, self.y + 1
            elif c == 0x09:
                self.x = min(self.w - 1, (self.x // 8 + 1) * 8)
            else:
                self.put(c)
            i += 1

    def picture(self):
        """The rows, each self.used cells"""
        h = max(self.rows) + 1 if self.rows else 0
        blank = [[0x20, 0x07]] * self.used
        return [self.rows[y][:self.used] if y in self.rows else blank for y in range(h)]


def xterm(i):
    """The RGB of xterm's colour i (16-255)"""
    if i < 232:
        i -= 16
        level = (0x00, 0x5F, 0x87, 0xAF, 0xD7, 0xFF)
        return level[i // 36], level[i // 6 % 6], level[i % 6]
    g = 8 + 10 * (i - 232)
    return g, g, g


def nearest(r, g, b):
    """The nearest of xterm's 16-255 to an RGB"""
    return min(range(16, 256), key=lambda i: sum((x - y) ** 2 for x, y in zip(xterm(i), (r, g, b))))


def wide(rows):
    """Whether a picture needs 256 colours (two attribute bytes a cell)"""
    return any((c[1] & 0xFF) > 15 or (c[1] >> 8) > 15 for r in rows for c in r)


def attr_bytes(row, two):
    """A row's attributes as the file has them"""
    if two:
        return bytes(b for c in row for b in (c[1] & 0xFF, c[1] >> 8))
    return bytes((c[1] & 0x0F) | (c[1] >> 8) << 4 for c in row)


def lua_string(bs):
    out = []
    for b in bs:
        if 0x20 <= b <= 0x7E and b not in (0x22, 0x5C):
            out.append(chr(b))
        else:
            out.append("\\x%02X" % b)
    return '"' + "".join(out) + '"'


def convert(data, width=None, ice=None, utf8=False):
    """(rows, w, sauce): rows a list of [[byte, attr], ...], attr fg | bg << 8;
    w the columns written, at most the width (where a line wraps)"""
    data, sauce = strip_sauce(data)
    if utf8:
        data = utf8_to_cp437(data)
    s = Screen(width or sauce.width or 80, sauce.ice if ice is None else ice)
    s.feed(data)
    return s.picture(), s.used, sauce


def to_lua(rows, w, sauce, name):
    two = wide(rows)
    out = ["-- %s: a picture for the HDMI screen (screen.picture, screen.blit)." % name,
           "-- Made by tools/ansi2lua.py; each row its characters (code page 437) and",
           "-- its attributes (%s)." % ("fg, bg: two bytes a cell" if two else "fg + 16 * bg"),
           "return {",
           "  w = %d, h = %d," % (w, len(rows))]
    if two:
        out.append("  colours = 256,")
    if sauce.title:
        out.append("  title = %s," % lua_string(sauce.title.encode("cp437", errors="replace")))
    if sauce.author:
        out.append("  author = %s," % lua_string(sauce.author.encode("cp437", errors="replace")))
    out.append("  rows = {")
    for r in rows:
        out.append("    { %s, %s }," % (lua_string(bytes(c[0] for c in r)),
                                       lua_string(attr_bytes(r, two))))
    out.append("  },")
    out.append("}")
    return "\n".join(out) + "\n"


def add_options(p):
    """The reading options, for this tool and tools/ans2png.py"""
    p.add_argument("--width", type=int, help="the wrap's column (default the SAUCE's, else 80)")
    g = p.add_mutually_exclusive_group()
    g.add_argument("--ice", dest="ice", action="store_true", default=None,
                   help="blink makes the background bright")
    g.add_argument("--no-ice", dest="ice", action="store_false", help="blink is ignored")
    p.add_argument("--utf8", action="store_true", help="the file is UTF-8, not code page 437")


def check_options(a):
    if a.width is not None and not 1 <= a.width <= 1000:
        sys.exit("ansi2lua: the width is 1 to 1000")


def main():
    p = argparse.ArgumentParser(description="ANSI art as a picture for the HDMI screen")
    p.add_argument("input")
    p.add_argument("-o", "--output")
    add_options(p)
    a = p.parse_args()
    check_options(a)
    data = open(a.input, "rb").read()
    rows, w, sauce = convert(data, a.width, a.ice, a.utf8)
    out = a.output or os.path.splitext(a.input)[0] + ".lua"
    open(out, "w", encoding="ascii", newline="\n").write(to_lua(rows, w, sauce, os.path.basename(out)))
    print("ansi2lua: %s: %d x %d%s" % (out, w, len(rows), " (%s)" % sauce.title if sauce.title else ""))


if __name__ == "__main__":
    main()
