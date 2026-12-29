# The core `pad`

Long, soft waves made from the harmonics of a sound, after Paul Nasca's PADsynth, in stereo.

```
SYNTH_CORE=pad qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

## How a wave is made

1. **Harmonics.** From a WAV file on the card, as a rule: its pitch is found, and how loud each multiple of it is. Or from a
   shape (saw, organ, a choir's ah), which is a formula.
2. **Each is spread** over a band of frequencies, so that one harmonic sounds as many players do.
3. **An inverse FFT,** with phases by chance, makes of it a wave 262,144 samples long. It loops without a seam, and
   never sounds like a loop. The same voice is the same wave each time.

This is done ten times, for ten octaves: each table has only the harmonics that fit it (a mipmap). Notes are played at
twice the audio rate (or more: `engine.oversampling`) and brought down with a filter, so that nothing folds.

A note reads its table at two places far apart, one for each side, which is the stereo. What plays then goes through a filter; the
amplitude has an envelope, and the voice's routes move the pitch, the level and the filter of each note by itself.

## Sounds from the card

Put WAV files in `samples/` on the card, in folders if you like, and reset. Each folder is a voice bank after the built-in
one, and each file in it a voice: that file, with all else at its default.

- **What to put there:** one held note of anything with a pitch. Mono or stereo, 8 to 32 bits, any rate. Of a longer file 0.7 s is
  used, from *Place* on (a quarter of the way in), so it may be as large as you like.
- **One cycle:** a file of up to 4096 samples is taken as one cycle of a wave, as single-cycle collections have them.
- **The pitch** is found from the sound. If it is an octave off, or there is none to find (a cymbal, a crowd), set *Root* to
  the key it was played at. The key you press is the pitch you hear, whatever the file's was.
- **A file that is not there, or cannot be read:** Problems says so, a plain wave plays, and the performance keeps the name.

## A voice

| Menu | What |
|---|---|
| Wave | *File* or *Shape*; *Bandwidth*, how wide a harmonic is (0 a plain tone, 40 many players, 200 a breath); *Spread*, how that grows with the harmonic; *Stretch*, the harmonics further apart (a bell) or closer; *Tilt*, brighter or darker; *Odd/Even*; *Formants*, whether what is loud stays at its frequency whatever the key, as a voice's does; *Place* and *Root*, for a file |
| Level, Stereo Width, Coarse, Fine, Velocity | Velocity: how much softer a soft note is |
| Envelope | the amplitude's attack, decay, sustain and release, 1 ms to 30 s |
| Note Filter | off, low (12 or 24 dB an octave), band or high; the cutoff as a key's number (60 is middle C's frequency); resonance; how far it follows the key and the velocity |
| EG 1 and 2, LFO 1 and 2, Route 1 to 8 | what moves each note by itself: the level, coarse and fine tuning, cutoff and resonance ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

**Changing the wave takes about half a second** on a Pi 4, most of it to see that the knob rests. Until then the old one plays, and held notes go
over to the new one without a gap. So nothing in the Wave menu can be moved by a curve or the matrix. All else but
Velocity and the envelopes' times moves at audio rate.

The mod wheel gives vibrato; any controller can open the filter instead. A TG plays up to 32 notes. TGs with the
same wave share it. A wave takes 5 MB, and is given back 10 seconds after nobody plays it.

## After the notes

All the notes of a TG go through its overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)). They are the TG's settings, not the voice's.
The Note Filter above is another: it is each note's.

## Its files

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/pad.lua`](lua/pad.lua) | the description, and the factory voices |
| [`lua/samples.lua`](lua/samples.lua) | the card's files; and what a wave is made with, given to [`wave.cpp`](wave.cpp) step by step by [`src/lua/prepare.lua`](../../lua/prepare.lua) |
| [`wave.cpp`](wave.cpp) | a wave: the file read, its pitch and harmonics, the tables |
| [`tonegenerator.cpp`](tonegenerator.cpp) | a note: the table read, the filter, the envelopes. Notes, pedals and glides are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)), and so is what all of them go through ([`audio/tgtone.h`](../../audio/tgtone.h)) |
| [`editor/`](editor/) | the patch editor's part: [`layout.json`](editor/layout.json), the order of its panel, and [`code.js`](editor/code.js), what [`samples.lua`](lua/samples.lua) says of a wave, in JavaScript |
| [`coreapi.cpp`](coreapi.cpp) | the natives that [`samples.lua`](lua/samples.lua) uses |

Why it is so, and what it costs: [`notes/engines.md`](../../../notes/engines.md). Tests: [`tests/host/pad`](../../../tests/host/pad/) (with `RENDER=FILE.wav` the factory voices, to
listen to, and `TONE="cutoff=50 ..."` through these; with `FIND="*.wav"` what pitch it hears in them), `SYNTH_CORE=pad tests/run-core.sh` ([`tests/core-pad.sh`](../../../tests/core-pad.sh)).
