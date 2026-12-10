#!/usr/bin/env python3
#
# Generates voice bank test cases for tests/lua/voices.lua (the equivalence
# test of lua/voices.lua against CSysExFileLoader):
#
#   OUTDIR/test/sysex/voice/...   .syx files and directories with the edge
#                                 cases of bank numbering, names, formats,
#                                 duplicates and nesting
#   OUTDIR/order.txt              the paths in the order they must be
#                                 created (directory order decides which
#                                 duplicate wins); "dir/" makes a directory
#   OUTDIR/hidden.txt             paths to mark hidden
#
# Usage: tests/gen-voice-tests.py OUTDIR

import os
import random
import sys

rng = random.Random(7)
out = sys.argv[1]
root = "test/sysex/voice"
order = []
hidden = []


def voice(name, top=128):
    v = bytearray(rng.randrange(top) for _ in range(118))
    return bytes(v) + name.encode("latin-1").ljust(10)[:10]


def bank_data(top=128, names=None):
    data = b""
    for i in range(32):
        name = names[i] if names else "".join(
            chr(rng.randrange(32, 127)) for _ in range(10))
        data += voice(name, top)
    return data


def syx(data, company=0x43, fmt=0x09, end=0xF7):
    checksum = (-sum(data)) & 0x7F
    return bytes([0xF0, company, 0x00, fmt, 0x20, 0x00]) + data + bytes([checksum, end])


def put(path, content=None):
    full = os.path.join(out, root, path)
    if content is None:
        os.makedirs(full, exist_ok=True)
        order.append(root + "/" + path + "/")
    else:
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "wb") as f:
            f.write(content)
        order.append(root + "/" + path)


put("")				# the voice directory itself
order[-1] = root + "/"

# names and numbering
put("0001_Normal.syx", syx(bank_data()))
put("0002_With Space.syx", syx(bank_data()))
put("3_" + "L" * 40 + ".syx", syx(bank_data()))
put("4.syx", syx(bank_data()))
put("5_.syx", syx(bank_data()))
put("6_upper.SYX", syx(bank_data()))
put("+7_plus.syx", syx(bank_data()))
put("0.syx", syx(bank_data()))			# bank 0: not supported
put("-3_minus.syx", syx(bank_data()))		# not supported
put("16384_max.syx", syx(bank_data()))		# the highest bank
put("16385_over.syx", syx(bank_data()))		# not supported
put("8_a_b_c.syx", syx(bank_data()))		# name "a_b_c"
put("abc.syx", syx(bank_data()))		# no number: invalid
put("notes.txt", b"hello\n")
put(".syx", syx(bank_data()))
put("9.sy", syx(bank_data()))

# formats
put("10_raw.syx", bank_data())			# headerless only
put("11_short.syx", syx(bank_data())[:100])
put("12_badcompany.syx", syx(bank_data(), company=0x41))
put("13_badformat.syx", syx(bank_data(), fmt=0x00))
put("14_noF7.syx", syx(bank_data(), end=0x00))
put("15_long.syx", syx(bank_data()) + bytes(900))	# junk after the end
put("16_rawshort.syx", bank_data()[:4000])
put("17_rawlong.syx", bank_data() + bytes(5))	# 4101 bytes: headerless only
put("18_empty.syx", b"")
put("19_bytes.syx", syx(bank_data(top=256)))	# 8-bit data: limits apply
put("20_zero.syx", syx(bytes(4096)))		# empty names (NUL)
put("21_names.syx", syx(bank_data(names=["AB\0CD", "\x7f\x7e~", "", "          ",
	"%s %d", "\xe9t\xe9"] + ["V%02d" % i for i in range(26)])))

# duplicates: the first in directory order wins
put("0001_dup.syx", syx(bank_data()))
put("22_valid.syx", syx(bank_data()))
put("0022_dupraw.syx", bank_data())

# a wrong checksum (loaded, with a warning), a wrong byte count, a name
# with spaces
bad = bytearray(syx(bank_data()))
bad[-2] ^= 0x01
put("24_bad checksum.syx", bytes(bad))
bad = bytearray(syx(bank_data()))
bad[4] = 0x10
put("25_badcount.syx", bytes(bad))
put("26_Two Words Here.syx", syx(bank_data()))

# hidden files are skipped
put("23_hidden.syx", syx(bank_data()))
hidden.append(root + "/23_hidden.syx")

# subdirectories: three levels are searched, a fourth is not
put("Yamaha")
put("Yamaha/30_sub.syx", syx(bank_data()))
put("Yamaha/0002_dupsub.syx", syx(bank_data()))
put("a")
put("a/b")
put("a/b/c")
put("a/b/c/31_deep.syx", syx(bank_data()))
put("a/b/c/d")
put("a/b/c/d/32_toodeep.syx", syx(bank_data()))
put("40_dir.syx")				# a directory with a bank name
put("40_dir.syx/41_inside.syx", syx(bank_data()))
put("empty")

# a sparse spread of banks for next up/down
for n in sorted(rng.sample(range(100, 16000), 40)):
    put("%05d_spread%d.syx" % (n, n), syx(bank_data()))

with open(os.path.join(out, "order.txt"), "w") as f:
    f.write("\n".join(order) + "\n")
with open(os.path.join(out, "hidden.txt"), "w") as f:
    f.write("\n".join(hidden) + "\n")
print("%s: %d voice test paths" % (out, len(order)))
