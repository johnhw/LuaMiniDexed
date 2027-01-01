# The core `sampler`

<!-- In the lists: soundfonts and WAV files from the card, in stereo (TinySoundFont) -->
Soundfonts (`.sf2`) and WAV files, by TinySoundFont (Bernhard Schelling) with six patches of ours
([`notes/upstream_patches.md`](../../../notes/upstream_patches.md)). In stereo.

```
SYNTH_CORE=sampler qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

## Soundfonts

Put them in `soundfonts/` on the card, in folders if you like, and reset. Each is a voice bank after
the built-in one, in the order of their names: `Grand`, and if it has more banks of its own `Grand 8`
(its variations of bank 8) and `Grand Drums` (128). The voice number is the program number, so
a program change means what it does to any player of soundfonts. A performance has a font by its file's
name, not by the bank's number.

- **Loading:** a font is read when a voice asks for it, about 5 MB a second. The TG plays on with
  the sound it had until then. TGs that play the same font share it.
- **Memory:** 16 bits a sample, as in the file: a 100 MB font takes 100 MB. A Pi with 1 GB has room for about 650 MB,
  shared with recordings. One that does not fit is refused, and Problems says so.
  One that no TG has is kept for a minute, or until another needs the memory.
- **A file that is not there, or is damaged:** Problems says so, the built-in font plays the preset nearest
  to it, and the performance keeps the name.
- **Not read:** SF3 (compressed), SFZ, 24-bit samples' last 8 bits, and the format's modulators; of
  these the usual ones are there: velocity, the mod wheel's vibrato, the pitch bend.

The built-in font, half a megabyte, is made by [`builtin.py`](builtin.py): 13 presets and drums, all computed.

## WAV files

Put them in `samples/` on the card (the pad reads them there too) and reset. Any rate, mono or stereo, 8 to 32 bits or float.

- **A file** is a voice of the bank `Samples`. It sounds as it is at the key it names itself (many sample editors write one), else at
  middle C (C3), and goes round if it has a loop.
- **A folder** is a voice of the bank `Kits`. If every file's name ends with a note (`Cello C2.wav`, `Cello F#2.wav`; C3 is middle C),
  or every file has a key of its own in it, it is an instrument: each plays the keys nearest to its own. Otherwise it is a drum kit: a file a key
  from C1 up, by name, so numbers in front of the names put them in order. A drum sounds to its end; files called `hat`, `hihat`, `hh`, `chh` or
  `ohh` end one another.
- **A recording:** **Last Take**, in the **Soundfont** menu, plays what was just recorded.
- A file in a folder can be chosen alone, in **File**; a script or a performance may name any on the card or a drive (`USB:/loops/rain.wav`).
- They are read as a soundfont is, and take as much memory: 16 bits a sample, 10 MB for a minute and three quarters of 48 kHz mono. A folder has up to 128 files;
  one that cannot be read is left out, and Problems says so.

## A voice

A preset of a font, and what is added to it:

| Menu | What |
|---|---|
| Soundfont | the file, its bank and the preset; Reverse (WAV files alone); Last Take |
| Sample | where a note starts in the sample and where it ends; whether it goes round (Loop); whether it sounds to its end though the key goes up |
| Level, Stereo Width | a font's presets differ in loudness; 0% is mono, 200% wider than it was |
| Coarse, Fine | Coarse plays another key, so its samples may be others too |
| Velocity | how much softer a soft note is: 99 as the format has it, 0 not at all |
| Note Filter | cutoff in semitones and resonance in dB, added to the font's own |
| Envelope | the font's own times, longer or shorter: 10 steps are twice as long |
| EG 1 and 2, LFO 1 and 2, Route 1 to 8 | what moves each note by itself: the level, the fine tuning, cutoff and resonance ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

After the notes come the TG's own overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)).

The mod wheel gives vibrato; any controller can open the filter instead. Level, Width, Fine, the filter and an
LFO's rate can be moved at audio rate by curves and the modulation matrix.

A note takes one voice of 64 for each layer of the preset that it is in: a stereo piano two. A TG plays up to
32 notes. When the 64 are used up, the quietest that is let go makes room.

## Its files

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/sampler.lua`](lua/sampler.lua) | the description, and the factory voices |
| [`lua/fonts.lua`](lua/fonts.lua) | the card's soundfonts: listed, and loaded by [`src/lua/prepare.lua`](../../lua/prepare.lua) |
| [`lua/wavfont.lua`](lua/wavfont.lua) | WAV files as a soundfont made in memory: which keys each has, and its tables. The samples are `font.cpp`'s |
| [`font.cpp`](font.cpp) | a font in memory: read in steps, checked, given back |
| [`tsfsynth.h`](tsfsynth.h) | TinySoundFont, as `font.cpp` and `tonegenerator.cpp` include it |
| [`tonegenerator.cpp`](tonegenerator.cpp) | which regions a note plays, and what moves them. Notes, pedals and glides are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`coreapi.cpp`](coreapi.cpp) | the natives that [`fonts.lua`](lua/fonts.lua) uses |
| [`builtin.py`](builtin.py) | makes the font that is in the kernel |
| [`editor/`](editor/) | the patch editor's: the panel's order ([`layout.json`](editor/layout.json)), what [`fonts.lua`](lua/fonts.lua) says ([`code.js`](editor/code.js)), and the built-in font as a file the page fetches ([`files.txt`](editor/files.txt)), with [`builtin.cpp`](editor/builtin.cpp) in the engine for it |

Tests: [`tests/host/sampler`](../../../tests/host/sampler/), `SYNTH_CORE=sampler tests/run-core.sh` ([`tests/core-sampler.sh`](../../../tests/core-sampler.sh)).
