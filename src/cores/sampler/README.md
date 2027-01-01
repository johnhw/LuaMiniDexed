# Sampler (the core `sampler`)

<!-- In the lists: soundfonts, SFZ and WAV files from the card, in stereo (TinySoundFont) -->
Soundfonts (`.sf2`), SFZ files and WAV files, by TinySoundFont (Bernhard Schelling) with seven patches of ours
([`notes/upstream_patches.md`](../../../notes/upstream_patches.md)). In stereo.

**To play it:** a TG's menu → **Synth** → **Sampler**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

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
- **Not read:** SF3 (compressed), 24-bit samples' last 8 bits, and the format's modulators; of
  these the usual ones are there: velocity, the mod wheel's vibrato, the pitch bend.

The built-in font, half a megabyte, is made by [`builtin.py`](builtin.py): 13 presets and drums, all computed.

## SFZ files

A `.sfz` is a text that says which WAV file each key plays. Put it in `soundfonts/` or `samples/`, with its WAV files where it looks for them (mostly a folder beside it), and reset.
Each is a voice of the bank `SFZ`.

- **Played:** ranges of keys and velocities, layers and crossfades between them (as a change in their middle), root key, tuning and key tracking, offset, end and loops, volume, pan, velocity tracking, the volume's envelope, a low pass
  filter with its envelope, groups that end one another (`off_by`), **round robin** (`seq_length`, `seq_position`), layers by chance (`lorand`, `hirand`); `<global>`, `<master>`, `<group>`, `<control>`, `#define` and `#include`.
- **Not played:** controllers that choose or shape samples, samples at the release of a key, key switches but for the one that is on at the start, other filters, equalisers, LFOs, the format's effects.
  Problems names what a file asks for and does not get, once as it is loaded.
- **WAV only.** Many free sets are FLAC or Ogg: convert the files, and change their names in the text:

  ```
  for f in samples/*.flac; do ffmpeg -i "$f" "${f%.flac}.wav"; done
  sed -i 's/\.flac/.wav/g' "My Set.sfz"
  ```

- **Size:** all its samples are read into memory, 16 bits each, like a soundfont's. There is no limit on how many files; about 4000 regions (half as many in stereo) is the most.
- Round robin goes on by the note, for each group of regions that start at the same key. Two TGs each have their own turn.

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
| Soundfont | the file, its bank and the preset; *Reverse* (WAV files alone); *Last Take* |
| Sample | *Start* and *End*: where a note starts in the sample and where it ends. *Loop*: whether it goes round. *To Its End*: whether it sounds to its end though the key goes up |
| Level, Stereo Width | a font's presets differ in loudness; 0% is mono, 200% wider than it was |
| Coarse, Fine | Coarse plays another key, so its samples may be others too |
| Velocity | how much softer a soft note is: 99 as the format has it, 0 not at all |
| Note Filter | cutoff in semitones and resonance in dB, added to the font's own |
| Envelope | attack, decay and release: the font's own times, longer or shorter. 10 steps are twice as long |
| EG 1 and 2, LFO 1 and 2, Routes (1 to 8) | what moves each note by itself: the level, the fine tuning, cutoff and resonance ([configuring.md](../../../docs/configuring.md#what-moves-each-note)) |

After the notes come the TG's own overdrive, volume, filter and compressor, as in every synth core ([configuring.md](../../../docs/configuring.md#other-synths)).

The mod wheel gives vibrato; any controller can open the filter instead. CC 74 is the cutoff, 71 the resonance, 73 the attack and 72 the release. Level, Width, Fine, the filter and an
LFO's rate can be moved at audio rate by curves and the modulation matrix.

A note takes one voice of 64 for each layer of the preset that it is in: a stereo piano two. A TG plays up to
32 notes. When the 64 are used up, the quietest that is let go makes room.

## Its files

To build a kernel with it:

```
SYNTH_CORE="dexed sampler" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/sampler.lua`](lua/sampler.lua) | the description, and the factory voices |
| [`lua/fonts.lua`](lua/fonts.lua) | the card's soundfonts: listed, and loaded by [`src/lua/prepare.lua`](../../lua/prepare.lua) |
| [`lua/wavfont.lua`](lua/wavfont.lua) | WAV files as a soundfont made in memory: which keys each has, and its tables. The samples are `font.cpp`'s |
| [`lua/sfz.lua`](lua/sfz.lua) | an SFZ file: read, and made into the same kind of tables |
| [`font.cpp`](font.cpp) | a font in memory: read in steps, checked, given back |
| [`tsfsynth.h`](tsfsynth.h) | TinySoundFont, as `font.cpp` and `tonegenerator.cpp` include it |
| [`tonegenerator.cpp`](tonegenerator.cpp) | which regions a note plays, and what moves them. Notes, pedals and glides are the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`coreapi.cpp`](coreapi.cpp) | the natives that [`fonts.lua`](lua/fonts.lua) uses |
| [`builtin.py`](builtin.py) | makes the font that is in the kernel |
| [`editor/`](editor/) | the patch editor's: the panel's order ([`layout.json`](editor/layout.json)), what [`fonts.lua`](lua/fonts.lua) says ([`code.js`](editor/code.js)), and the built-in font as a file the page fetches ([`files.txt`](editor/files.txt)), with [`builtin.cpp`](editor/builtin.cpp) in the engine for it |

Tests: [`tests/host/sampler`](../../../tests/host/sampler/), `SYNTH_CORE=sampler tests/run-core.sh` ([`tests/core-sampler.sh`](../../../tests/core-sampler.sh)).
