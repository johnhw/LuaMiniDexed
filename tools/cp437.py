# cp437.py: code page 437, the PC's character set, which the HDMI screen
# draws: each byte's Unicode character, and the line characters' arms. Used
# by tools/psf2c.py (the font, cp437.lua and cp437.h) and tools/ansi2lua.py.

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
