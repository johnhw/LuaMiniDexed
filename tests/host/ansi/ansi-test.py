#!/usr/bin/env python3
#
# Host test of tools/ansi2lua.py (ANSI art as pictures for the HDMI screen):
# small pictures made here as bytes (colours, cursor moves, the wrap, SAUCE
# and iCE, TAB and SUB, erasing, UTF-8, 256 colours), each checked cell by
# cell; then each written as Lua and read back by LuaJIT, which must give
# the same bytes (the escapes). Run by ansi-test.sh.
#
# Usage: ansi-test.py LUAJIT

import os
import runpy
import subprocess
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "..", "tools"))
import ansi2lua                 # noqa: E402

failed = 0
cases = []


def check(ok, what):
    global failed
    if not ok:
        failed += 1
        print("FAILED: " + what)


def row(rows, y):
    """A row as (text, attrs): text with the bytes as latin-1, attrs a list,
    each fg | bg << 4 if both are of the 16, else (fg, bg)"""
    r = rows[y]
    def a(v):
        fg, bg = v & 0xFF, v >> 8
        return fg | bg << 4 if fg < 16 and bg < 16 else (fg, bg)
    return bytes(c[0] for c in r).decode("latin-1"), [a(c[1]) for c in r]


def case(name, data, **kw):
    rows, w, sauce = ansi2lua.convert(data, **kw)
    cases.append((name, rows, w, sauce))
    return rows, w, sauce


ESC = b"\x1b["

# 1. colours: bold is a bright fg, bright codes, reverse, a reset
rows, w, _ = case("colours", ESC + b"0;1;31mA" + ESC + b"0;44mB" + ESC + b"33;1;45mC" + ESC +
                  b"0m D" + ESC + b"92mE" + ESC + b"101mF" + ESC + b"7mG" + ESC + b"27;22;39;49mH")
t, a = row(rows, 0)
check(t.startswith("ABC DEFGH"), "colours: the text (%r)" % t[:9])
check(a[:9] == [0x09, 0x47, 0x5B, 0x07, 0x07, 0x0A, 0x9A, 0xA9, 0x07],
      "colours: the attributes (%s)" % " ".join("%02X" % x for x in a[:9]))
check(w == 9 and len(rows) == 1 and len(a) == 9, "colours: 9 wide (the columns written), one row")

# 2. cursor moves: forward, place, save and restore, up, back
rows, _, _ = case("moves", b"AB" + ESC + b"3CC" + ESC + b"2;5HD" + ESC + b"sE" + ESC + b"1;1HF" +
                  ESC + b"uG" + ESC + b"AH" + ESC + b"2DI" + ESC + b"HJ" + ESC + b"1;300fK")
t0, _ = row(rows, 0)
t1, _ = row(rows, 1)
check(t0[:7] == "JB   IH" and t0[79] == "K", "moves: row 1 (%r ... %r)" % (t0[:7], t0[79]))
check(t1[:6] == "    DG", "moves: row 2 (%r)" % t1[:6])

# 3. the wrap: a character in the last column goes on to the next line; a
# full line's CR LF then leaves a blank one (as ansilove)
rows, w, _ = case("wrap", b"ABCDEF\r\nG\r\nWXYZ\r\nQ", width=4)
got = [row(rows, y)[0] for y in range(len(rows))]
check(got == ["ABCD", "EF  ", "G   ", "WXYZ", "    ", "Q   "], "wrap: %r" % got)

# 4. SAUCE: its comments and record stripped, its width and iCE flag taken
def sauce(width, ice, title, comments=0):
    rec = bytearray(b"SAUCE00")
    rec += title.encode("cp437").ljust(35, b" ") + b"Author".ljust(20, b" ") + b"Group".ljust(20, b" ")
    rec += b"20261219" + (0).to_bytes(4, "little") + bytes([1, 1])
    rec += width.to_bytes(2, "little") + (0).to_bytes(6, "little")
    rec += bytes([comments, 1 if ice else 0]) + b"IBM VGA".ljust(22, b"\0")
    assert len(rec) == 128
    note = (b"COMNT" + b"a comment".ljust(64, b" ") * comments) if comments else b""
    return b"\x1a" + note + bytes(rec)


body = ESC + b"5;41mX" + ESC + b"0mabcdefgh"
rows, w, s = case("sauce", body + sauce(6, True, "Test picture", comments=2))
check(w == 6 and s.title == "Test picture" and s.author == "Author", "sauce: width and title")
check(row(rows, 0)[0] == "Xabcde" and row(rows, 1)[0] == "fgh   ", "sauce: wrapped at its width")
check(row(rows, 0)[1][0] == 0x97 and len(rows) == 2, "sauce: iCE: blink is a bright background")
rows, _, _ = case("no-ice", body + sauce(6, True, "T"), ice=False)
check(row(rows, 0)[1][0] == 0x17, "--no-ice: blink ignored")
rows, _, _ = case("no-sauce", body, width=6)
check(row(rows, 0)[1][0] == 0x17, "no SAUCE: no iCE")

# 5. TAB, SUB (the end), the PC's symbols as bytes
rows, _, _ = case("tab", b"A\tB\x01\x03\x7f\x1aJUNK")
t, _ = row(rows, 0)
check(t == "A       B\x01\x03\x7f", "tab, symbols, SUB: %r" % t)

# 6. erasing: K to the end of the line in the colour, 2J
rows, _, _ = case("erase", b"XXXXXXXX\r" + ESC + b"2C" + ESC + b"44m" + ESC + b"K" + ESC + b"0m\r\n" +
                  b"gone" + ESC + b"2J" + b"top")
t, a = row(rows, 0)
check(t == "top" and len(rows) == 1, "2J clears and goes home (%r, %d rows)" % (t, len(rows)))
rows, _, _ = case("erase-line", b"XXXXXXXX\r" + ESC + b"2C" + ESC + b"44m" + ESC + b"K")
t, a = row(rows, 0)
check(t[:8] == "XX      " and a[1] == 0x07 and a[2] == 0x47 and a[79] == 0x47, "K erases in the colour")

# 7. UTF-8: lines, an accent, a symbol below 0x20 (not a control), one
# code page 437 lacks
rows, _, _ = case("utf8", "┌─┐é→♪日\r\n╚═╝".encode("utf-8"), utf8=True)
t0, _ = row(rows, 0)
t1, _ = row(rows, 1)
check(t0[:7].encode("latin-1") == b"\xDA\xC4\xBF\x82\x1A\x0D?", "utf8: row 1 %r" % t0[:7])
check(t1[:3].encode("latin-1") == b"\xC8\xCD\xBC", "utf8: row 2 %r" % t1[:3])

# 8. 256 colours: xterm's places, RGB as the nearest of them; bold does not
# brighten one above 7
rows, _, _ = case("256", ESC + b"38;5;12mA" + ESC + b"48;5;200mB" + ESC + b"38;2;1;2;3;41mC" +
                  ESC + b"0;1;38;5;100mD" + ESC + b"38;2;255;135;0mE")
_, a = row(rows, 0)
check(a[:5] == [0x0C, (12, 200), (16, 1), (100, 0), (208, 0)], "256 colours: %s" % (a[:5],))
check(ansi2lua.wide(rows) and not ansi2lua.wide(case("narrow", ESC + b"1;31mA")[0]),
      "two attribute bytes only when needed")
check('colours = 256' in ansi2lua.to_lua(rows, 80, ansi2lua.Sauce(), "x.lua"), "colours = 256 written")

# 9. nothing at all
rows, _, _ = case("empty", b"" + sauce(80, False, "Empty"))
check(rows == [], "an empty picture has no rows")

# Each written as Lua and read back by LuaJIT: the same bytes
luajit = sys.argv[1]
with tempfile.TemporaryDirectory() as d:
    for name, rows, w, s in cases:
        path = os.path.join(d, name + ".lua")
        open(path, "w", newline="\n").write(ansi2lua.to_lua(rows, w, s, name + ".lua"))
        want = "%d %d\n" % (w, len(rows)) + "".join(
            "%s %s\n" % (bytes(c[0] for c in r).hex(), ansi2lua.attr_bytes(r, ansi2lua.wide(rows)).hex())
            for r in rows)
        script = ("local t = dofile(arg[1]) "
                  "local function hex(s) return (s:gsub('.', function(c) return ('%02x'):format(c:byte()) end)) end "
                  "io.write(t.w, ' ', t.h, '\\n') "
                  "for _, r in ipairs(t.rows) do io.write(hex(r[1]), ' ', hex(r[2]), '\\n') end")
        got = subprocess.run([luajit, "-e", script.replace("arg[1]", repr(path))],
                             capture_output=True, text=True)
        check(got.returncode == 0 and got.stdout == want, "%s: read back by LuaJIT the same%s" %
              (name, (": " + got.stderr.strip()) if got.stderr else ""))

# The command line: a file in, a file out
with tempfile.TemporaryDirectory() as d:
    src = os.path.join(d, "pic.ans")
    open(src, "wb").write(ESC + b"1;33mHi" + sauce(10, False, "Hi"))
    r = subprocess.run([sys.executable, os.path.join(HERE, "..", "..", "..", "tools", "ansi2lua.py"), src],
                       capture_output=True, text=True)
    out = os.path.join(d, "pic.lua")
    check(r.returncode == 0 and os.path.exists(out) and 'title = "Hi"' in open(out).read(),
          "the command line: pic.ans -> pic.lua (%s)" % r.stdout.strip())

# The pictures in examples/pictures: made again as they were
with tempfile.TemporaryDirectory() as d:
    pics = os.path.join(HERE, "..", "..", "..", "examples", "pictures")
    r = subprocess.run(["bash", os.path.join(pics, "make.sh"), d], capture_output=True, text=True)
    check(r.returncode == 0, "examples/pictures/make.sh: " + r.stderr.strip())
    for name in sorted(f for f in os.listdir(pics) if f.endswith(".lua")):
        made = os.path.join(d, name)
        check(os.path.exists(made) and open(made, "rb").read() == open(os.path.join(pics, name), "rb").read(),
              "examples/pictures/%s: as make.sh makes it" % name)

# Convert a synthetic TheDraw API response. The test needs no network or third-party fonts.
importer = runpy.run_path(os.path.join(HERE, "..", "..", "..", "tools", "fetch-ansi-font.py"))
font = {"type": 2, "spacing": 1, "glyphs": {"65": {"w": 3, "h": 2, "rows": [[[219, 44], [34, 15]]]}}}
with tempfile.TemporaryDirectory() as d:
    out = os.path.join(d, "font.lua")
    with open(out, "w") as stream:
        stream.write(importer["font_lua"](font, "test.TDF", 0, 2))
    lua = """local f = dofile(arg[0])
    assert(f.height == 2 and f.gap == 1 and f.space == 2)
    local row = f.glyphs.A[1]
    assert(row[1] == string.char(219, 34, 32) and row[2] == string.char(44, 15, 7))
    """
    got = subprocess.run([sys.argv[1], "-e", lua, out], capture_output=True, text=True)
    check(got.returncode == 0, "TheDraw API colour bytes survive conversion: " + got.stderr)
font["type"] = 1
font["glyphs"]["65"]["rows"] = [[[219, None]]]
result = importer["font_lua"](font, "test.TDF", 0, 2)
check('      "\\xDB  ",' in result, "TheDraw block fonts use the screen foreground")
font["glyphs"]["65"]["h"] = 33
try:
    importer["font_lua"](font, "test.TDF", 0, 2)
except ValueError:
    pass
else:
    check(False, "TheDraw rejects fonts taller than the runtime limit")

print("ansi2lua: %d pictures, %s" % (len(cases), "%d checks failed" % failed if failed else "all passed"))
sys.exit(1 if failed else 0)
