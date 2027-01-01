# Pad (the core `pad`)

<!-- In the lists: long, soft waves made from the harmonics of a WAV file or of a computed sound, as PADsynth makes them -->
Long, soft waves made from the harmonics of a sound, after Paul Nasca's PADsynth, in stereo.

**To play it:** a TG's menu → **Synth** → **Pad**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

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
| Level, Stereo Width, Coarse, Fine | how loud, how wide, and the tuning |
| Envelope | the amplitude's, as a DX7 operator has it, with the same names, numbers and curves: four rates and four levels, of which the fourth is where it goes once the key is up; Output Level; the level by the key (Break Point, a depth and a curve to each side); Rate Scaling; Velocity Sens.; and how far LFO 1 moves it |
| Pitch EG | the DX7's: four rates and levels, 50 for none, over 8, 2, 1 or half an octave |
| LFO 1 | the DX7's, one for all the TG's notes: its six waves, Speed, Delay, Key Sync, the depths for pitch and level, and Pitch Mod Sens., which the mod wheel's vibrato goes by too: at 0 there is none |
| Note Filter | off, low (12 or 24 dB an octave), band or high; the cutoff as a key's number (60 is middle C's frequency); resonance; how far it follows the key and the velocity |
| EG 1 and 2, LFO 2, Routes (1 to 8) | what moves each note by itself: the level, coarse and fine tuning, cutoff and resonance; the EGs with four rates and levels too. LFO 1 may be a route's source as well ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

**Changing the wave takes about half a second** on a Pi 4, most of it to see that the knob rests. Until then the old one plays, and held notes go
over to the new one without a gap. So nothing in the Wave menu can be moved by a curve or the matrix. The level, the
tuning, the filter, LFO 1's speed and depths, LFO 2's rate and the routes' depths move at audio rate; the envelopes go in steps, and a held note follows them.

**A fourth level above 0 sounds on** after the key is up, as on the DX7: until its place is needed for another note, or a panic, All Sound Off, another voice, performance or synth ends it.

The mod wheel gives vibrato; any controller can give that, a tremolo (*Level*, by A Mod Sens.) or open the filter.
CC 74 is the cutoff, 71 the resonance, 73 the attack and 72 the release. A TG plays up to 32 notes. TGs with the
same wave share it. A wave takes 5 MB, and is given back 10 seconds after nobody plays it.

## How a wave is made

1. **Harmonics.** From a WAV file on the card, as a rule: its pitch is found, and how loud each multiple of it is. Or from a
   shape (saw, organ, a choir's ah), which is a formula.
2. **Each is spread** over a band of frequencies, so that one harmonic sounds as many players do.
3. **An inverse FFT,** with phases by chance, makes of it a wave 262,144 samples long. It loops without a seam, and
   never sounds like a loop. The same voice is the same wave each time.

This is done ten times, for ten octaves: each table has only the harmonics that fit it (a mipmap). Notes are played at
twice the audio rate (or more: `engine.oversampling`) and brought down with a filter, so that nothing folds.

A note reads its table at two places far apart, one for each side, which is the stereo. What plays then goes through a filter; the
amplitude has a DX7's envelope, and the voice's routes move the pitch, the level and the filter of each note by itself.

## After the notes

All the notes of a TG go through its overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)). They are the TG's settings, not the voice's.
The Note Filter above is another: it is each note's.

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed pad" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/pad.lua`](lua/pad.lua) | the description, and the factory voices |
| [`lua/samples.lua`](lua/samples.lua) | the card's files; and what a wave is made with, given to [`wave.cpp`](wave.cpp) step by step by [`src/lua/prepare.lua`](../../lua/prepare.lua) |
| [`wave.cpp`](wave.cpp) | a wave: the file read, its pitch and harmonics, the tables |
| [`tonegenerator.cpp`](tonegenerator.cpp) | a note: what moves it, and the block it makes, two notes at a time. Its envelopes and first LFO are [`audio/dx7notes.h`](../../audio/dx7notes.h). Notes, pedals and glides are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)), and so is what all of them go through ([`audio/tgtone.h`](../../audio/tgtone.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`loops.h`](loops.h) | its loops over samples: the table read, the filter, the gains, the width. Quick ones: what each does, in plain lines, is in the [test](../../../tests/host/pad/loops-test.cpp) |
| [`editor/`](editor/) | the patch editor's part: [`layout.json`](editor/layout.json), the order of its panel, and [`code.js`](editor/code.js), what [`samples.lua`](lua/samples.lua) says of a wave, in JavaScript |
| [`coreapi.cpp`](coreapi.cpp) | the natives that [`samples.lua`](lua/samples.lua) uses |

Why it is so, and what it costs: [`notes/engines.md`](../../../notes/engines.md). Tests: [`tests/host/pad`](../../../tests/host/pad/) (with `RENDER=FILE.wav` the factory voices, to
listen to, and `TONE="cutoff=50 ..."` through these; with `FIND="*.wav"` what pitch it hears in them), `SYNTH_CORE=pad tests/run-core.sh` ([`tests/core-pad.sh`](../../../tests/core-pad.sh)).
