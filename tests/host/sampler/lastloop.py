# lastloop.py OUT [PAD]: a soundfont of one sample, a sine whose loop ends with the last of the file's samples; PAD: as
# many zeros after it (the format asks for 46, and small tools leave them out)
import math
import struct
import sys

wave = [int(20000 * math.sin(2 * math.pi * i / 100)) for i in range(4800)]
data = wave + [0] * int(sys.argv[2] if len(sys.argv) > 2 else 0)


def chunk(name, body):
    return name + struct.pack("<I", len(body)) + body + b"\0" * (len(body) % 2)


def group(name, body):
    return chunk(b"LIST", name + body)


def text(s):
    return s.ljust(20, b"\0")


index, none, mod = struct.pack("<HH", 0, 0), struct.pack("<HH", 1, 0), bytes(10)
tables = {
    b"phdr": text(b"Sine") + struct.pack("<HHHIII", 0, 0, 0, 0, 0, 0) + text(b"EOP") + struct.pack("<HHHIII", 0, 0, 1, 0, 0, 0),
    b"pbag": index + none, b"pmod": mod, b"pgen": struct.pack("<HHHH", 41, 0, 0, 0),
    b"inst": text(b"Sine") + struct.pack("<H", 0) + text(b"EOI") + struct.pack("<H", 1),
    b"ibag": index + struct.pack("<HH", 2, 0), b"imod": mod,
    b"igen": struct.pack("<HHHHHH", 54, 1, 53, 0, 0, 0),        # (it loops; sample 0)
    b"shdr": text(b"Sine") + struct.pack("<IIIIIBbHH", 0, len(wave), 0, len(wave), 48000, 69, 0, 0, 1) + text(b"EOS") + bytes(26),
}
body = b"sfbk" + group(b"INFO", chunk(b"ifil", struct.pack("<HH", 2, 1)))
body += group(b"sdta", chunk(b"smpl", struct.pack("<%dh" % len(data), *data)))
body += group(b"pdta", b"".join(chunk(k, v) for k, v in tables.items()))
with open(sys.argv[1], "wb") as f:
    f.write(b"RIFF" + struct.pack("<I", len(body)) + body)
