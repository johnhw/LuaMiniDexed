#!/usr/bin/env python3
#
# Makes the soundfont that is in the kernel (builtin.sf2), so that the core sampler sounds
# with no file on the card, and when a file is not there. Every sample is computed here:
# loops of a few cycles, one an octave; an ensemble a second long, in stereo; drums. The same
# file each time. The presets have General MIDI's numbers, one or two of each family; a program
# between two of them plays the one below it, as in any font (CToneGenerator::Preset).
#
# Usage: builtin.py OUT.sf2
#
import cmath
import math
import struct
import sys

PI2 = 2 * math.pi


class Random:                           # (our own: Python's may change)
    def __init__(self, seed):
        self.x = seed

    def __call__(self):                 # 0 to 1
        self.x = (self.x * 1103515245 + 12345) & 0x7FFFFFFF
        return self.x / 0x80000000


def hz(key):
    return 440 * 2 ** ((key - 69) / 12)


# ---- the file

class Font:
    def __init__(self):
        self.smpl, self.shdr, self.inst, self.phdr = bytearray(), [], [], []

    # data: floats; loop: the whole of it, else played once. rate: samples a second at key
    def sample(self, name, data, rate, key, loop):
        start, n = len(self.smpl) // 2, len(data)
        peak = max(abs(x) for x in data) or 1
        for i in range(n + 46):         # (what comes after: the loop's start again, or nothing)
            x = data[i % n] if loop else data[i] if i < n else 0
            self.smpl += struct.pack("<h", int(round(x / peak * 30000)))
        end = start + n + (8 if loop else 0)
        self.shdr.append((name, start, end, start, start + n, rate, key))
        return len(self.shdr) - 1

    # zones: [(sample, (low key, high key), { generator: value })]; gens: every zone's
    def preset(self, name, bank, program, zones, **gens):
        self.inst.append((name, [(s, keys, {**gens, **own}) for s, keys, own in zones]))
        self.phdr.append((name, program, bank, len(self.inst) - 1))

    def write(self, path):
        def chunk(name, data):
            return name + struct.pack("<I", len(data)) + data + (b"\0" if len(data) % 2 else b"")

        def text(name, s):
            s = s.encode() + b"\0"
            return chunk(name, s + (b"\0" if len(s) % 2 else b""))

        def z20(s):
            return s.encode()[:19].ljust(20, b"\0")

        phdr = pbag = pgen = inst = ibag = igen = shdr = b""
        for i, (name, program, bank, n) in enumerate(self.phdr):
            phdr += z20(name) + struct.pack("<HHHIII", program, bank, i, 0, 0, 0)
            pbag += struct.pack("<HH", i, 0)
            pgen += struct.pack("<HH", 41, n)
        phdr += z20("EOP") + struct.pack("<HHHIII", 0, 0, len(self.phdr), 0, 0, 0)
        pbag += struct.pack("<HH", len(self.phdr), 0)
        pgen += struct.pack("<HH", 0, 0)
        bags = gens = 0
        for name, zones in self.inst:
            inst += z20(name) + struct.pack("<H", bags)
            for sample, keys, own in zones:
                ibag += struct.pack("<HH", gens, 0)
                igen += struct.pack("<HBB", 43, *keys)
                gens += 1
                for g, v in own.items():
                    igen += struct.pack("<Hh", GEN[g], int(round(v)))
                    gens += 1
                igen += struct.pack("<HH", 53, sample)
                gens += 1
                bags += 1
        inst += z20("EOI") + struct.pack("<H", bags)
        ibag += struct.pack("<HH", gens, 0)
        igen += struct.pack("<HH", 0, 0)
        for name, start, end, loop, loop_end, rate, key in self.shdr:
            shdr += z20(name) + struct.pack("<IIIIIBbHH", start, end, loop, loop_end, rate, key, 0, 0, 1)
        shdr += z20("EOS") + struct.pack("<IIIIIBbHH", 0, 0, 0, 0, 0, 0, 0, 0, 0)
        mod = bytes(10)
        info = b"INFO" + chunk(b"ifil", struct.pack("<HH", 2, 1)) + text(b"isng", "EMU8000") + \
            text(b"INAM", "MiniDexed built-in")
        pdta = b"pdta" + b"".join(chunk(n, d) for n, d in (
            (b"phdr", phdr), (b"pbag", pbag), (b"pmod", mod), (b"pgen", pgen), (b"inst", inst),
            (b"ibag", ibag), (b"imod", mod), (b"igen", igen), (b"shdr", shdr)))
        body = b"sfbk" + chunk(b"LIST", info) + chunk(b"LIST", b"sdta" + chunk(b"smpl", bytes(self.smpl))) + \
            chunk(b"LIST", pdta)
        with open(path, "wb") as f:
            f.write(chunk(b"RIFF", body))


GEN = {"lfo_pitch": 6, "env_pitch": 7, "cutoff": 8, "q": 9, "env_cutoff": 11, "pan": 17,
       "lfo_delay": 23, "lfo_rate": 24, "env_attack": 26, "env_decay": 28, "env_sustain": 29,
       "env_release": 30, "attack": 34, "hold": 35, "decay": 36, "sustain": 37, "release": 38,
       "key_decay": 40, "attenuation": 48, "loop": 54, "scale": 56, "group": 57}


def tc(seconds):                        # timecents
    return 1200 * math.log2(seconds)


def cents(f):                           # a cutoff in Hz
    return 1200 * math.log2(f / 8.176)


# ---- the sounds

font = Font()
OCTAVES = [(36, 0, 41), (48, 42, 53), (60, 54, 65), (72, 66, 77), (84, 78, 89), (96, 90, 127)]


# A loop for each octave: cycles of the sum of partials(k), k the times of the note's own
# frequency (in cycles-ths: 1 / cycles is the finest), up to 15 kHz
def loops(name, cycles, partials, count=512):
    zones = []
    for key, low, high in OCTAVES:
        f = hz(key)
        rate = 32000
        n = cycles * max(1, int(count * f / rate / cycles + 0.5))       # cycles in it
        size = int(round(rate * n / f))
        size = max(64, min(size, 2 * count))
        rate = int(round(f * size / n))
        data = [0.0] * size
        for ratio, level, phase in partials:
            turns = int(round(ratio * n))
            if ratio * f > min(15000, 0.46 * rate) or turns < 1:
                continue
            w = PI2 * turns / size
            for i in range(size):
                data[i] += level * math.sin(w * i + phase)
        zones.append((font.sample(f"{name} {key}", data, rate, key, True), (low, high), {"loop": 1}))
    return zones


def saw(tilt=1.0, most=60):
    return [(k, 1 / k ** tilt, 0) for k in range(1, most)]


def with_(zones, **own):
    return [(s, keys, {**g, **own}) for s, keys, g in zones]


strings_piano = loops("String", 1, [(k, 1 / k ** 1.2 * (0.25 if k % 7 == 0 else 1), k * k * 0.7) for k in range(1, 40)])
saws = loops("Saw", 1, saw())
sines = loops("Sine", 1, [(1, 1, 0), (2, 0.05, 1)])
tines = loops("Tine", 1, [(14, 1, 0)], 512)
squares = loops("Square", 1, [(k, 1 / k, 0) for k in range(1, 60, 2)])
drawbars = loops("Drawbars", 2, [(0.5, 0.7, 0), (1.5, 0.35, 1), (1, 1, 2), (2, 0.7, 3), (3, 0.4, 4), (4, 0.45, 5),
                                 (5, 0.12, 0), (6, 0.15, 1), (8, 0.3, 2)])
bells = loops("Bell", 16, [(0.5, 0.35, 0), (1, 0.8, 1), (1.1875, 0.6, 2), (1.5, 0.35, 3), (2, 0.9, 4), (2.75, 0.4, 5),
                           (3, 0.3, 0), (4.0625, 0.25, 1), (5.4375, 0.2, 2), (6.8125, 0.12, 3)], 2048)
reeds = loops("Reed", 1, [(k, (1 / k) * (1.6 if 3 <= k <= 6 else 0.8), k) for k in range(1, 30)])

font.preset("Soft Piano", 0, 0, strings_piano, attack=tc(0.002), decay=tc(14), key_decay=45, sustain=1000,
            release=tc(0.35), cutoff=cents(900), env_cutoff=3600, env_attack=tc(0.002), env_decay=tc(3),
            env_sustain=1000, attenuation=0)
font.preset("Tine Piano", 0, 4, with_(sines, decay=tc(12), key_decay=30, sustain=1000, release=tc(0.3)) +
            with_(tines, decay=tc(1.6), sustain=1000, release=tc(0.2), attenuation=420), attack=tc(0.001),
            lfo_rate=1200 * math.log2(5 / 8.176))
font.preset("Bell", 0, 14, bells, attack=tc(0.001), decay=tc(16), key_decay=30, sustain=1000, release=tc(3), attenuation=60)
font.preset("Drawbar Organ", 0, 16, drawbars, attack=tc(0.005), release=tc(0.04), attenuation=100)
font.preset("Plucked", 0, 24, saws, attack=tc(0.001), decay=tc(5), key_decay=40, sustain=1000, release=tc(0.25),
            cutoff=cents(500), env_cutoff=4200, env_attack=tc(0.001), env_decay=tc(0.9), env_sustain=1000)
font.preset("Finger Bass", 0, 32, with_(saws) + with_(sines, attenuation=60), attack=tc(0.002), decay=tc(9),
            sustain=300, release=tc(0.12), cutoff=cents(260), env_cutoff=2600, env_attack=tc(0.001),
            env_decay=tc(0.7), env_sustain=900, q=40)


# An ensemble: each partial a band as wide as a dozen players are apart, its phases at random,
# so that the loop is a second with no seam (Paul Nasca's PADsynth), one for each ear
def fft(a):
    n = len(a)
    j = 0
    for i in range(1, n):
        bit = n >> 1
        while j & bit:
            j ^= bit
            bit >>= 1
        j |= bit
        if i < j:
            a[i], a[j] = a[j], a[i]
    size = 2
    while size <= n:
        w = [cmath.exp(2j * math.pi * k / size) for k in range(size // 2)]
        for i in range(0, n, size):
            for k in range(size // 2):
                u, v = a[i + k], a[i + k + size // 2] * w[k]
                a[i + k], a[i + k + size // 2] = u + v, u - v
        size *= 2
    return a


def ensemble(key, seed, wide=22, size=16384, rate=22050):
    rnd, f = Random(seed), hz(key)
    bins = [0.0] * (size // 2)
    for k in range(1, 60):
        fk = f * k
        if fk > 9500:
            break
        level = 1 / k ** 1.1 * (0.6 + 0.4 * math.cos(k * 1.7))
        width = max((2 ** (wide / 1200) - 1) * fk, 1.0)
        middle = fk * size / rate
        spread = width * size / rate
        for b in range(max(1, int(middle - 4 * spread)), min(size // 2, int(middle + 4 * spread) + 2)):
            bins[b] += level / spread * math.exp(-0.5 * ((b - middle) / spread) ** 2) * math.sqrt(spread)
    a = [0j] * size
    for b, x in enumerate(bins):
        if x:
            a[b] = cmath.rect(x, PI2 * rnd())
    return [z.real for z in fft(a)]


ensembles = []
for key, low, high in ((48, 0, 56), (65, 57, 74), (82, 75, 127)):
    for side, pan in ((0, -450), (1, 450)):
        s = font.sample(f"Ensemble {key} {'LR'[side]}", ensemble(key, key * 10 + side), 22050, key, True)
        ensembles.append((s, (low, high), {"loop": 1, "pan": pan}))

font.preset("Strings", 0, 48, ensembles, attack=tc(0.12), release=tc(0.5), attenuation=40)
font.preset("Brass", 0, 61, saws, attack=tc(0.03), decay=tc(6), sustain=60, release=tc(0.12), cutoff=cents(700),
            env_cutoff=2900, env_attack=tc(0.09), env_decay=tc(1.5), env_sustain=450)
font.preset("Reed", 0, 64, reeds, attack=tc(0.03), release=tc(0.09), cutoff=cents(3500), lfo_pitch=9,
            lfo_delay=tc(0.4), lfo_rate=1200 * math.log2(5.2 / 8.176))
font.preset("Flute", 0, 72, sines, attack=tc(0.06), release=tc(0.12), lfo_pitch=11, lfo_delay=tc(0.35),
            lfo_rate=1200 * math.log2(5 / 8.176))
font.preset("Square Lead", 0, 80, squares, attack=tc(0.004), release=tc(0.09), cutoff=cents(5000), attenuation=50)
font.preset("Saw Lead", 0, 81, saws, attack=tc(0.004), release=tc(0.12), cutoff=cents(6000), attenuation=20)
font.preset("Warm Pad", 0, 88, ensembles, attack=tc(0.9), release=tc(1.8), cutoff=cents(900), env_cutoff=1200,
            env_attack=tc(2.5), env_decay=tc(4), env_sustain=500, attenuation=0)

# ---- the drums

RATE = 32000


def drum(seconds, fn, seed=1):
    rnd = Random(seed)
    n = int(seconds * RATE)
    return [fn(i / RATE, rnd() * 2 - 1) * min(1, (n - i) / 200) for i in range(n)]


def swept(f0, f1, time):                # a sine that falls from f0 to f1: its phase at t
    return lambda t: PI2 * (f1 * t + (f0 - f1) * time * (1 - math.exp(-t / time)))


def highpass(data, a):                  # one pole, twice
    for _ in range(2):
        y = last = 0.0
        for i, x in enumerate(data):
            y = a * (y + x - last)
            last, data[i] = x, y
    return data


def metal(seconds, decay, seed):        # six squares that are not in tune, and noise
    fs = (263, 400, 421, 474, 587, 845)

    def fn(t, noise):
        s = sum(1 if (f * 1.6 * t) % 1 < 0.5 else -1 for f in fs) / 6
        return (0.6 * s + 0.5 * noise) * math.exp(-t / decay)
    return highpass(drum(seconds, fn, seed), 0.55)


body = swept(190, 47, 0.035)
kick = drum(0.45, lambda t, n: math.sin(body(t)) * math.exp(-t / 0.13) + 0.25 * n * math.exp(-t / 0.003))
rim = drum(0.06, lambda t, n: (math.sin(PI2 * 1700 * t) + 0.6 * math.sin(PI2 * 460 * t)) * math.exp(-t / 0.009))
shell = swept(330, 185, 0.02)
snare = highpass(drum(0.3, lambda t, n: 0.9 * math.sin(shell(t)) * math.exp(-t / 0.06) + 0.9 * n * math.exp(-t / 0.08), 5), 0.97)
clap = highpass(drum(0.3, lambda t, n: n * (math.exp(-t / 0.07) * 0.6 +
                sum(math.exp(-(t - d) / 0.006) for d in (0, 0.011, 0.023) if t >= d)), 9), 0.88)
tom = drum(0.5, lambda t, n: math.sin(PI2 * (100 * t + 60 * 0.05 * (1 - math.exp(-t / 0.05)))) * math.exp(-t / 0.15) +
           0.06 * n * math.exp(-t / 0.02), 3)
hat, open_hat, crash = metal(0.12, 0.022, 11), metal(0.55, 0.16, 12), metal(1.1, 0.32, 13)
cowbell = drum(0.3, lambda t, n: ((1 if (540 * t) % 1 < 0.5 else -1) + (1 if (800 * t) % 1 < 0.5 else -1)) * math.exp(-t / 0.07))


drums = {}                              # [name] = its sample: several keys may have it


def hit(name, data, key, first, last, scale=0, **own):
    if name not in drums:
        drums[name] = font.sample(name, data, RATE, key, False)
    return (drums[name], (first, last), {"scale": scale, "release": tc(2), **own})


font.preset("Drums", 128, 0, [
    hit("Kick", kick, 36, 0, 36),
    hit("Rim", rim, 37, 37, 37, attenuation=100),
    hit("Snare", snare, 38, 38, 38), hit("Clap", clap, 39, 39, 39), hit("Snare", snare, 38, 40, 40),
    hit("Tom", tom, 45, 41, 41, 60), hit("Hat", hat, 42, 42, 42, group=1, attenuation=120, pan=120),
    hit("Tom", tom, 45, 43, 43, 60), hit("Hat", hat, 42, 44, 44, group=1, attenuation=180, pan=120),
    hit("Tom", tom, 45, 45, 45, 60), hit("Open Hat", open_hat, 46, 46, 46, group=1, attenuation=140, pan=120),
    hit("Tom", tom, 45, 47, 48, 60), hit("Crash", crash, 49, 49, 49, attenuation=80, pan=-150),
    hit("Tom", tom, 45, 50, 50, 60), hit("Crash", crash, 49, 51, 55, attenuation=220, pan=-200),
    hit("Cowbell", cowbell, 56, 56, 56, attenuation=150), hit("Crash", crash, 49, 57, 57, attenuation=90, pan=150),
    hit("Crash", crash, 49, 58, 127, attenuation=220, pan=200),
])

font.write(sys.argv[1])
