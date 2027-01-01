#!/usr/bin/env python3
"""WAV files for waves.lua and "sampler-test waves", and some that are none: waves.py DIR"""
import math
import os
import struct
import sys

D = sys.argv[1]
os.makedirs(D, exist_ok=True)


def chunk(name, data):
    return name + struct.pack("<I", len(data)) + data + (b"\0" if len(data) % 2 else b"")


def wav(name, sides, kind="16", rate=48000, smpl=None, extensible=False, cut=0):
    def value(x):
        if kind == "8":
            return struct.pack("<B", int(round(x * 127)) + 128)
        if kind == "24":
            return struct.pack("<i", int(round(x * 8388607)))[:3]
        if kind == "32":
            return struct.pack("<i", int(round(x * 2147483000)))
        if kind == "float":
            return struct.pack("<f", x)
        return struct.pack("<h", int(round(x * 32767)))
    bits = {"float": 32}.get(kind) or int(kind)
    data = b"".join(value(s[i]) for i in range(len(sides[0])) for s in sides)
    tag = 3 if kind == "float" else 1
    fmt = struct.pack("<HHIIHH", 0xFFFE if extensible else tag, len(sides), rate, rate * len(sides) * bits // 8, len(sides) * bits // 8, bits)
    if extensible:
        fmt += struct.pack("<HHIH", 22, bits, 3, tag) + bytes(14)
    body = b"WAVE" + chunk(b"LIST", b"INFOjunk?") + chunk(b"fmt ", fmt) + (smpl or b"") + chunk(b"data", data)
    body = chunk(b"RIFF", body)
    with open(os.path.join(D, name), "wb") as f:
        f.write(body[:len(body) - cut])


def sine(hz, seconds, level=0.5, rate=48000):
    return [level * math.sin(2 * math.pi * hz * i / rate) for i in range(int(seconds * rate))]


def smpl(key, first=None, last=None, fraction=0):
    loops = b"" if first is None else struct.pack("<IIIIII", 0, 0, first, last, 0, 0)
    return chunk(b"smpl", struct.pack("<9I", 0, 0, 20833, key, fraction, 0, 0, 1 if loops else 0, 0) + loops)


C3 = 261.6255653
for kind in "8", "16", "24", "32", "float":
    wav("form%s.wav" % kind, [sine(C3, 0.5), sine(C3, 0.5, 0.25)], kind, extensible=kind in ("24", "float"))
wav("mono.wav", [sine(C3, 0.5)])
wav("cut.wav", [sine(C3, 0.5)], cut=24000)
wav("looped.wav", [sine(1000, 0.1)], smpl=smpl(83, 480, 480 + 48 * 20 - 1))     # (whole cycles of 1 kHz; its key says B4)
wav("steps.wav", [[(i // 4800) * 0.1 + 0.1 for i in range(24000)]])              # five levels of 0.1 s
wav("fast.wav", [sine(C3, 0.5, rate=96000)], rate=96000)
os.makedirs(os.path.join(D, "kit"), exist_ok=True)
for n, name in enumerate(("1 kick", "2 snare", "3 hh closed", "4 hh open", "5 chat")):
    wav("kit/%s.wav" % name, [sine(200 + 100 * n, 0.3)])
with open(os.path.join(D, "kit/0 broken.wav"), "wb") as f:
    f.write(b"RIFF\x10\0\0\0WAVEnope")
os.makedirs(os.path.join(D, "tuned"), exist_ok=True)
wav("tuned/low_C2.wav", [sine(C3 / 2, 0.3)])
wav("tuned/low_C4.wav", [sine(C3 * 2, 0.3, 0.25)])
open(os.path.join(D, "text.wav"), "w").write("not a wave at all")
open(os.path.join(D, "empty.wav"), "w").close()
wav("nothing.wav", [[0.0] * 4])
wav("law.wav", [[0.1] * 100], "8")
law = bytearray(open(os.path.join(D, "law.wav"), "rb").read())
law[law.index(b"fmt ") + 8] = 7                                                 # (mu-law)
open(os.path.join(D, "law.wav"), "wb").write(law)
