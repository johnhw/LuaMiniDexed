#!/bin/bash
#
# How close examples/scripts/dx7eg.lua comes to the engine's own envelopes, as heard: dx7eg-compare.lua plays ten cases, the
# engine's on the left and the script's on the right. For each: the mean and the worst difference of the two sides' peaks
# in 256 frames (dB, where either is above -60 dB of the loudest case), and the worst past the first 30 ms.
#
# Usage: tools/render/dx7eg-compare.sh       (what render.sh needs, and python3)
#
set -e
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
cat > "$WORK/perf.lua" <<'LUA'
local function tg(channel, pan)
  return { channel = channel, pan = pan, volume = 100, compressor = { enabled = false }, reverb_send = 0 }
end
return { load_scripts = "dx7eg", tg = { tg(1, 0), tg(2, 127) }, effects = { compressor = { enabled = false } } }
LUA
"$HERE/render.sh" "$WORK/perf.lua" "$HERE/dx7eg-compare.lua" "$WORK/out.wav" tgs=2 volume=127 > "$WORK/said"
python3 -I - "$WORK/out.wav" "$WORK/said" <<'PY'
import array, math, struct, sys
b = open(sys.argv[1], "rb").read()
at = 12
while b[at:at + 4] != b"data":
    if b[at:at + 4] == b"fmt ":
        rate = struct.unpack("<I", b[at + 12:at + 16])[0]
    at += 8 + struct.unpack("<I", b[at + 4:at + 8])[0]
sound = array.array("f", b[at + 8:at + 8 + struct.unpack("<I", b[at + 4:at + 8])[0]])
db = lambda x: 20 * math.log10(x) if x > 0 else -200
Chunk = 256
cases = []
for line in open(sys.argv[2]):
    if not line.startswith("case "):
        continue
    _, start, total, name = line.rstrip("\n").split(" ", 3)
    first, frames = int(float(start) * rate), int(float(total) * rate)
    # (the note is where either side begins)
    while first * 2 < len(sound) and not (abs(sound[first * 2]) > 1e-4 or abs(sound[first * 2 + 1]) > 1e-4):
        first += 1
    blocks = []
    for k in range(first, min(first + frames, len(sound) // 2) - Chunk, Chunk):
        blocks.append([max(abs(x) for x in sound[2 * k + side:2 * (k + Chunk):2]) for side in (0, 1)])
    cases.append((name, blocks))
top = max((max(b) for _, blocks in cases for b in blocks), default=0)
for name, blocks in cases:
    diffs = [(abs(db(l / top) - db(r / top)), i * Chunk * 1000 / rate) for i, (l, r) in enumerate(blocks) if max(l, r) > top / 1000]
    worst = max(diffs)
    print("%-36s mean %.2f dB  worst %.2f dB at %5.0f ms, %.2f after 30 ms" % (
        name, sum(d for d, _ in diffs) / len(diffs), worst[0], worst[1], max(d for d, ms in diffs if ms >= 30)))
sys.exit(0 if cases else "dx7eg-compare: nothing was played: " + open(sys.argv[2]).read())
PY
