#!/usr/bin/env python3
"""Fetch one TheDraw font from MOTD ANSI Logo Maker and write HDMI font data."""
import argparse
import json
from pathlib import Path
import re
from urllib.parse import urlencode
from urllib.request import urlopen

from ansi2lua import lua_string

API = "https://malm.santo.fr/api.php"
NAME = re.compile(r"[A-Za-z0-9._-]+\.tdf", re.IGNORECASE)
MAX_DOWNLOAD = 8 * 1024 * 1024
MAX_FONT = 256 * 1024


def fetch(**params):
    with urlopen(f"{API}?{urlencode(params)}", timeout=20) as response:
        raw = response.read(MAX_DOWNLOAD + 1)
    if len(raw) > MAX_DOWNLOAD:
        raise ValueError("the response is too large")
    return json.loads(raw)


def cells(row, width, colour):
    if not isinstance(row, list) or len(row) > width:
        raise ValueError("invalid glyph row")
    chars, attrs = bytearray(b" " * width), bytearray(b"\x07" * width)
    for at, pair in enumerate(row):
        char, attr = pair
        chars[at] = char
        if colour:
            attrs[at] = attr
    if colour:
        return "{ " + lua_string(chars) + ", " + lua_string(attrs) + " }"
    return lua_string(chars)


def font_lua(font, source, variant, space):
    colour = font["type"] == 2
    gap = font["spacing"]
    if not 0 <= gap <= 32:
        raise ValueError("font spacing exceeds 32 columns")
    glyphs = sorted((int(key), glyph) for key, glyph in font["glyphs"].items())
    height = 0
    lines = []
    for code, glyph in glyphs:
        width, rows = glyph["w"], glyph["rows"]
        if not 33 <= code <= 126 or not 1 <= width <= 192 or not isinstance(rows, list):
            raise ValueError("invalid glyph code, width or rows")
        height = max(height, glyph["h"], len(rows))
        if height > 32:
            raise ValueError("font exceeds 32 rows")
        encoded = [cells(row, width, colour) for row in rows] or [cells([], width, colour)]
        lines.append("    [" + lua_string(bytes([code])) + "] = {")
        lines.extend("      " + row + "," for row in encoded)
        lines.append("    },")
    if not lines or height < 1:
        raise ValueError("font has no glyphs")
    title = f"-- MOTD ANSI Logo Maker, {source}, variant {variant} (third-party font)."
    header = [title, "return {", f"  height = {height}, space = {space}, gap = {gap},", "  glyphs = {"]
    result = "\n".join(header + lines + ["  },", "}", ""])
    if len(result) > MAX_FONT:
        raise ValueError("converted font exceeds 256 KiB")
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("font", nargs="?", help="exact .TDF file name from --list")
    parser.add_argument("--list", action="store_true", help="list available .TDF files")
    parser.add_argument("--variant", default=0, type=int, help="variant index, starting at 0")
    parser.add_argument("--space", default=4, type=int, help="width of a space (default 4)")
    parser.add_argument("-o", "--output", type=Path, help="write a new Lua data file to this path")
    args = parser.parse_args()
    try:
        if args.list:
            if args.font:
                parser.error("choose --list or give a font name")
            names = fetch(action="list")
            if not isinstance(names, list) or not all(isinstance(n, str) for n in names):
                raise ValueError("invalid font list")
            # The service lists some filenames its fetch endpoint rejects.
            print(*(name for name in names if NAME.fullmatch(name)), sep="\n")
            return
        if not args.font or not NAME.fullmatch(args.font):
            parser.error("give a .TDF file name as shown by --list")
        if args.variant < 0 or not 1 <= args.space <= 192:
            parser.error("variant must be nonnegative and space must be 1 to 192")
        fonts = fetch(action="font", file=args.font)["fonts"]
        if not 0 <= args.variant < len(fonts):
            raise ValueError(f"{args.font} has {len(fonts)} variants")
        result = font_lua(fonts[args.variant], args.font, args.variant, args.space)
        suffix = f"-{args.variant}" if args.variant else ""
        output = args.output or Path(f"{Path(args.font).stem.lower()}{suffix}.lua")
        with output.open("x", encoding="ascii") as stream:
            stream.write(result)
        print(output)
    except (OSError, ValueError, TypeError, KeyError, AttributeError) as error:
        parser.exit(1, f"fetch-ansi-font: {error}\n")


if __name__ == "__main__":
    main()
