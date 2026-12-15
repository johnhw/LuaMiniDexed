#!/usr/bin/env python3
#
# Generates performance test cases for tests/lua/perffile.lua (the equivalence
# test of lua/perffile.lua against CPerformanceConfig):
#
#   OUTDIR/test/perf/*.ini      single files: number formats, channels,
#                               syntax errors, line ends, ...
#   OUTDIR/performance/...      bank directories and file names with the
#                               edge cases of the bank and performance lists
#   OUTDIR/order.txt            the bank tree's paths in the order they must
#                               be created (directory order matters for
#                               duplicates); "dir/" ends a directory
#   OUTDIR/hidden.txt           paths (relative to OUTDIR) to mark hidden
#
# No case may make the C++ version crash: names whose number part has no
# digits would (std::stoi throws, and exceptions are disabled).
#
# The cases are ini files, as performances were until Step 11. With --lua
# they are then converted (tools/ini2lua.py): each *.ini file to a *.lua
# file (a file the old version did not load is left out), and in every
# name, the lists included, ".ini" becomes ".lua" (".INI" ".LUA"), so the
# listing cases stay the same. qemu/make-sd.sh copies the --lua cases onto
# the SD image; tests/host/perf-equiv.sh checks the conversions.
#
# Usage: tests/gen-perf-tests.py OUTDIR [--lua]

import os
import random
import re
import sys

sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "tools"))

TG_SETTINGS = [
    "BankNumber", "VoiceNumber", "MIDIChannel", "Volume", "Pan", "Detune",
    "Cutoff", "Resonance", "NoteLimitLow", "NoteLimitHigh", "NoteShift",
    "ReverbSend", "PitchBendRange", "PitchBendStep", "PortamentoMode",
    "PortamentoGlissando", "PortamentoTime", "VoiceData", "MonoMode",
    "ModulationWheelRange", "ModulationWheelTarget", "FootControlRange",
    "FootControlTarget", "BreathControlRange", "BreathControlTarget",
    "AftertouchRange", "AftertouchTarget",
]
GLOBAL_SETTINGS = [
    "CompressorEnable", "ReverbEnable", "ReverbSize", "ReverbHighDamp",
    "ReverbLowDamp", "ReverbLowPass", "ReverbDiffusion", "ReverbLevel",
]


def write(path, text, newline="\n"):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "wb") as f:
        f.write(text.replace("\n", newline).encode("latin-1"))


def voice_data(rng):
    return " ".join("%02X" % rng.randrange(100) for _ in range(156))


def single_files(out):
    rng = random.Random(42)
    d = os.path.join(out, "test", "perf")

    write(os.path.join(d, "empty.ini"), "")
    write(os.path.join(d, "one.ini"), "Volume1=80\n")

    # every setting for 16 TGs, random values
    lines = []
    for t in range(1, 17):
        for s in TG_SETTINGS:
            if s == "VoiceData":
                v = voice_data(rng)
            elif s in ("Detune", "NoteShift"):
                v = str(rng.randrange(-99, 100))
            elif s == "MIDIChannel":
                v = str(rng.choice([0, 1, 5, 16, 17, 255]))
            else:
                v = str(rng.randrange(128))
            lines.append("%s%d=%s" % (s, t, v))
    for s in GLOBAL_SETTINGS:
        lines.append("%s=%d" % (s, rng.randrange(100)))
    full = "\n".join(lines) + "\n"
    write(os.path.join(d, "full16.ini"), full)
    write(os.path.join(d, "full16-crlf.ini"), full, "\r\n")
    write(os.path.join(d, "full16-noeol.ini"), full.rstrip("\n"))

    write(os.path.join(d, "channels.ini"),
          "MIDIChannel1=0\nMIDIChannel2=1\nMIDIChannel3=16\nMIDIChannel4=17\n"
          "MIDIChannel5=255\nMIDIChannel6=-1\nMIDIChannel7=abc\nMIDIChannel8=0x10\n")
    write(os.path.join(d, "nochannels.ini"),
          "".join("MIDIChannel%d=0\n" % t for t in range(1, 17)))
    write(os.path.join(d, "voices.ini"),
          "VoiceNumber1=0\nVoiceNumber2=1\nVoiceNumber3=32\n"
          "VoiceNumber4=4294967295\nVoiceNumber5=4294967296\nVoiceNumber6=-1\n"
          "VoiceNumber7=\nBankNumber1=4294967295\nBankNumber2=99999999999\n")
    signed = ["-5", "--5", "-0x10", "-", "2147483647", "2147483648",
              "-2147483647", "-2147483648", "+5", "-+5", "- 5", "0x7fffffff",
              "-012", "", "abc", "5x"]
    write(os.path.join(d, "signed.ini"),
          "".join("Detune%d=%s\nNoteShift%d=%s\n" % (i + 1, v, i + 1, v)
                  for i, v in enumerate(signed)))
    write(os.path.join(d, "bools.ini"),
          "MonoMode1=2\nMonoMode2=0\nMonoMode3=x\nCompressorEnable=0\n"
          "ReverbEnable=7\nReverbSize=-1\nReverbLevel=0x63\n")
    write(os.path.join(d, "numbers.ini"),
          "Volume1=0x40\nPan1=010\nCutoff1=12abc\nResonance1= 5\n"
          "ReverbSend1=4294967295\nVolume17=5\nVolume0=5\n")
    write(os.path.join(d, "voicedata.ini"),
          "VoiceData1=%s\nVoiceData2=\nVoiceData3=not hex\n" % voice_data(rng))
    write(os.path.join(d, "syntax.ini"),
          "Volume1=10\nPan1=20\nthis line has no equals sign\nVolume2=30\n")
    write(os.path.join(d, "syntax-tab.ini"), "Volume1=10\tx\nVolume2=30\n")
    write(os.path.join(d, "section.ini"),
          "Volume1=10\n[Other]\nVolume2=30\n")
    write(os.path.join(d, "duplicate.ini"), "Volume1=10\nVolume1=20\n")
    write(os.path.join(d, "comments.ini"),
          "# comment\nVolume1=10\n  # indented comment\n\nPan1=#5\n")


BANKS = {
    # name: [performance file names]; "/" at the end makes a directory
    "005_Edge": [
        "000001_First.ini", "000002_Second.ini", "000002_Dup.ini",
        "000000_Zero.ini", "000129_Big.ini", "000128_Last.ini",
        "000003_.ini", "000003_AfterEmpty.ini", "000004_UPPER.INI",
        "000016_Before.ini", "000016_.ini",
        "000005_x.inibak", "000006_Hidden.ini",
        "000007_A very long performance name.ini", "000008_Exactly14chars.ini",
        "000009_Dir.ini/", "readme.txt", "00010_Short.ini", "+00011_Plus.ini",
        "-00012_Neg.ini", " 00013_Space.ini", "000014_Fourteen chars.ini",
        "000015_Nested.ini",
    ],
    "005_Edge2": ["000001_InDuplicateBank.ini"],
    "006_Empty": [],
    "000_Zero": ["000001_X.ini"],
    "129_TooBig": ["000001_X.ini"],
    "05_Short": ["000001_X.ini"],
    "-01_Negative": ["000001_X.ini"],
    "+07_Plus": ["000001_InPlus.ini"],
    " 11_Space": ["000001_InSpace.ini"],
    "012_A bank name that is too long": ["000001_X.ini"],
    "013_Hidden": ["000001_InHidden.ini"],
}
HIDDEN = ["performance/005_Edge/000006_Hidden.ini", "performance/013_Hidden"]
NOT_A_DIR = "009_File"


def banks(out):
    p = os.path.join(out, "performance")
    order = []
    for bank, files in BANKS.items():
        os.makedirs(os.path.join(p, bank), exist_ok=True)
        order.append("performance/%s/" % bank)
        for i, f in enumerate(files):
            path = os.path.join(p, bank, f)
            order.append("performance/%s/%s" % (bank, f))
            if f.endswith("/"):
                os.makedirs(path, exist_ok=True)
            else:
                write(path, "Volume1=%d\nMIDIChannel1=1\n" % (i + 1))
    write(os.path.join(p, NOT_A_DIR), "a file where a bank directory may be\n")
    order.append("performance/" + NOT_A_DIR)
    write(os.path.join(out, "order.txt"), "\n".join(order) + "\n")
    write(os.path.join(out, "hidden.txt"), "\n".join(HIDDEN) + "\n")


def lua_name(name):
    """.ini (any case) at the end of each part of a path, or before "bak",
    to .lua (in the same case)"""
    def part(p):
        return re.sub(r"\.(ini|INI|Ini)(?=(bak)?$)",
                      lambda m: "." + {"ini": "lua", "INI": "LUA", "Ini": "Lua"}[m.group(1)], p)
    return "/".join(part(p) for p in name.split("/"))


def to_lua(out):
    import ini2lua
    for root, dirs, files in os.walk(out, topdown=False):
        for f in files:
            path = os.path.join(root, f)
            new = os.path.join(root, lua_name(f))
            if f.lower().endswith(".ini"):
                with open(path, "rb") as fh:
                    text = ini2lua.convert_performance(fh.read(), path, lambda msg: None)
                os.remove(path)
                if text is not None:
                    ini2lua.write_text(new, text)
            elif new != path:
                os.rename(path, new)
        for d in dirs:
            if lua_name(d) != d:
                os.rename(os.path.join(root, d), os.path.join(root, lua_name(d)))
    for lst in ("order.txt", "hidden.txt"):
        path = os.path.join(out, lst)
        with open(path) as f:
            lines = [lua_name(l.rstrip("\n")) for l in f]
        with open(path, "w") as f:
            f.write("\n".join(lines) + "\n")


def main():
    args = [a for a in sys.argv[1:] if a != "--lua"]
    if len(args) != 1:
        sys.exit("usage: gen-perf-tests.py OUTDIR [--lua]")
    out = args[0]
    single_files(out)
    banks(out)
    if "--lua" in sys.argv:
        to_lua(out)


if __name__ == "__main__":
    main()
