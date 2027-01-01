# The core `grain`

<!-- In the lists: clouds of grains: short pieces of a WAV file or of a computed sound, each from a place, at a pitch and to a side left to chance; slow motion, freezing, pulse trains -->
A granular synth. A key held is a cloud of grains: short pieces of a sound, ten or a hundred a second, each from a place, at a pitch and to a side that the voice's ranges leave to chance. So a second of anything can be held, slowed
down, frozen or torn apart. In stereo. **A draft:** its voices may still change.

```
SYNTH_CORE="dexed grain" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

## Sounds

**From the card:** WAV files in `samples/`, in folders if you like, the same that the sampler and the pad have. Put them there and reset. Each folder is a voice bank after the built-in one, and each file in it a voice: that file, with all
else at its default. Mono or stereo, 8 to 32 bits, any rate; a minute in mono takes 5 MB of memory, and two seconds to read. Of a stereo file each grain has one side, and is heard there.

**Computed,** with no file (*Shape*): a choir that sings its way through the vowels, strings, bells, drops of water, wind. Six seconds each, and different all along, so that it matters where a grain is from.

A file that is not there, or cannot be read: Problems says so, a plain tone plays, and the performance keeps the name.

## A voice

| Menu | What |
|---|---|
| Sound | *File* or *Shape*. *Root*: the key that plays it as it is; 0 is its own, if the file says one, else middle C |
| Position, Spray | where in the sound the grains are from, and how far about that place. Spray 100 is anywhere |
| Scan | how fast the place goes on, whatever the key: 100 as fast as the sound is, 25 four times as slow, 0 frozen, below 0 backwards. So a melody or a beat can be slowed down at its own pitch, and played at another with its own speed |
| Size, Rate | how long a grain is, and how many there are a second. They overlap if size times rate is more than a second's worth: 100 ms at 40 Hz is four at once |
| Jitter | how uneven they are: 0 a clock, 100 rain |
| Rate Track | 100: twice as many an octave up |
| Scatter, Octaves, Reverse | how far off the key's pitch they may be; how many are an octave up or down; how many go backwards |
| Shape | how a grain comes and goes: -100 struck and dying away, 0 a hump, 100 swelling and cut |
| Level, Stereo Width, Coarse, Fine, Key Track | Key Track 0: every key plays the sound as it is |
| Envelope, Pitch EG, LFO 1, EG 1 and 2, LFO 2, Routes (1 to 8) | a DX7's, as [the pad](../pad/README.md#a-voice) has them. All in the Grains menu can be moved for each note by itself: LFO 2 to *Position* goes slowly to and fro through a sound, EG 1 to *Scatter* lets a note fall apart |

**To begin:** a recording of a voice, Size 200, Rate 30, Spray 2, Scan 0, and turn Position. Then a Scan of 20.

**A row of pulses:** with Jitter 0 and a Rate above 30 Hz or so the grains themselves are a tone. Rate 261.6 and Rate Track 100 put it in tune; with Key Track 0 and a Size of a few ms the sound then only colours it, as a mouth does (*Vowel Pulse*).

The mod wheel gives vibrato; EG Bias moves the position. A pitch bend or a vibrato moves the grains that sound already; all else is read as each grain begins. Volume, filter, overdrive and compressor are the TG's, as in every synth.

**How many:** 16 notes, and 128 grains a TG (fewer if *Polyphony* is less). More than that are left out. The loudness stays about the same however many there are at once.

## From a script

The ranges are parameters like any other, so `synth.voice_put` and the modulation matrix set them (`voice.grain.position`). One grain by itself, exact to the sample:

```lua
-- a row of grains that gets faster, from TG 1's sound
local at = 0
for i = 1, 30 do
  synth.grain(1, { at = i * 3, size = 60, pitch = i % 5 * 12 / 5, pan = i % 2 * 100 - 50, delay = at })
  at = at + 200 / (1 + i * 0.2)
end
```

`at` in % of the sound, `size` and `delay` in ms, `pitch` in semitones from the sound as it is, `level` in dB, `pan` and `shape` from -100 to 100, `reverse`; each may be left out. It gives `false` if as many grains sound as can. They need no note,
go through the TG's volume and effects, and a panic ends them.

## Its files

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/grain.lua`](lua/grain.lua) | the description, and the factory voices |
| [`lua/clips.lua`](lua/clips.lua) | the card's files, got ready step by step by [`src/lua/prepare.lua`](../../lua/prepare.lua); `synth.grain` |
| [`clip.cpp`](clip.cpp) | the sounds in memory: a file read, or a shape computed. What a WAV file says of itself is read by [`src/lua/wavhead.lua`](../../lua/wavhead.lua), its samples by [`audio/wavsamples.h`](../../audio/wavsamples.h), both the sampler's too |
| [`tonegenerator.cpp`](tonegenerator.cpp) | the grains: when each begins, and what it adds to a block. Envelopes and LFO 1 are [`audio/dx7notes.h`](../../audio/dx7notes.h); notes, pedals and glides the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`coreapi.cpp`](coreapi.cpp) | the natives that [`clips.lua`](lua/clips.lua) uses |
| [`editor/`](editor/) | the patch editor's part: [`layout.json`](editor/layout.json), the order of its panel, and [`code.js`](editor/code.js), which gets a shape made |

Why it is so, and what it costs: [`notes/engines.md`](../../../notes/engines.md). Tests: [`tests/host/grain`](../../../tests/host/grain/) (with `RENDER=FILE.wav` the factory voices, to listen to), `SYNTH_CORE=grain tests/run-core.sh`
([`tests/core-grain.sh`](../../../tests/core-grain.sh)).
