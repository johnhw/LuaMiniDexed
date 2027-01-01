# Granular (the core `grain`)

<!-- In the lists: clouds of grains: short pieces of a WAV file or of a computed sound, each from a place, at a pitch and to a side left to chance; slow motion, freezing, pulse trains -->
A granular synth. A key held is a cloud of grains: short pieces of a sound, ten or a hundred a second, each from a place, at a pitch and to a side that the voice's ranges leave to chance. So a second of anything can be held, slowed
down, frozen or torn apart. In stereo. What plays another TG's sound (TG, Feedback, Freeze) is on trial, and may still change.

**To play it:** a TG's menu → **Synth** → **Granular**, then turn **Voice** through its factory voices. What is below is under **Edit Voice**. The release's card has it.

## Sounds

**From the card:** WAV files in `samples/`, in folders if you like, the same that the sampler and the pad have. Put them there and reset. Each folder is a voice bank after the built-in one, and each file in it a voice: that file, with all
else at its default. Mono or stereo, 8 to 32 bits, any rate; a minute in mono takes 5 MB of memory, and two seconds to read. Of a stereo file each grain has one side, and is heard there.

**Computed,** with no file (*Shape*): a choir that sings its way through the vowels, strings, bells, drops of water, wind. Six seconds each, and different all along, so that it matters where a grain is from.

**Of another TG,** as it plays (*Sound → TG*): [below](#what-another-tg-plays).

A file that is not there, or cannot be read: Problems says so, a plain tone plays, and the performance keeps the name.

## A voice

| Menu | What |
|---|---|
| Sound | *File* or *Shape*. *Root*: the key that plays it as it is; 0 is its own, if the file says one, else middle C |
| TG, Feedback, Freeze | [what another TG plays](#what-another-tg-plays) |
| Position, Spray | where in the sound the grains are from, and how far about that place. Spray 100 is anywhere |
| Scan | how fast the place goes on, whatever the key: 100 as fast as the sound is, 25 four times as slow, 0 frozen, below 0 backwards. So a melody or a beat can be slowed down at its own pitch, and played at another with its own speed |
| Size, Rate | how long a grain is, and how many there are a second. They overlap if size times rate is more than a second's worth: 100 ms at 40 Hz is four at once |
| Jitter | how uneven they are: 0 a clock, 100 rain |
| Rate Track | 100: twice as many an octave up |
| Scatter, Octaves, Reverse | how far off the key's pitch they may be; how many are an octave up or down; how many go backwards |
| Fade | how a grain comes and goes: -100 struck and dying away, 0 a hump, 100 swelling and cut |
| Level, Stereo Width, Coarse, Fine, Key Track | Key Track 0: every key plays the sound as it is |
| Envelope, Pitch EG, LFO 1, EG 1 and 2, LFO 2, Routes (1 to 8) | a DX7's, as [the pad](../pad/README.md#a-voice) has them. All in the Grains menu can be moved for each note by itself: LFO 2 to *Position* goes slowly to and fro through a sound, EG 1 to *Scatter* lets a note fall apart |

**To begin:** a recording of a voice, Size 200, Rate 30, Spray 2, Scan 0, and turn Position. Then a Scan of 20.

**A row of pulses:** with Jitter 0 and a Rate above 30 Hz or so the grains themselves are a tone. Rate 261.6 and Rate Track 100 put it in tune; with Key Track 0 and a Size of a few ms the sound then only colours it, as a mouth does (*Vowel Pulse*).

The mod wheel gives vibrato; a controller's EG Bias (TG menu → Modulation) moves the position, as CC 74 does. CC 71 is the spray, 73 the attack and 72 the release. A pitch bend or a vibrato moves the grains that sound already; all else is read as each grain begins. Volume, filter, overdrive and compressor are the TG's, as in every synth.

**How many:** 16 notes, and 128 grains a TG (fewer if *Polyphony* is less). More than that are left out. The loudness stays about the same however many there are at once.

## What another TG plays

Set *Sound → TG* to another TG's number, and the grains are of what that TG has played in the last ten seconds or so, whichever synth it plays. File and Shape then do nothing.

**To begin:** a piano or a pad on TG 1, *Cloud of TG 1* on TG 2, both on the same MIDI channel. Each key plays a note and its cloud. Now turn TG 1's volume down: the cloud stays, as it is taken before the volume and the filter.

- *Position* is how long ago: 0 is now, 10 about a second, 100 some ten. *Spray* is how far about that.
- *Scan* 0 keeps so long behind. Above 0 the grains catch up, below 0 they fall back further.
- *Key Track* 0 plays it at its own pitch. Above 0 the key transposes it once more.
- *Feedback* puts the grains' own sound back in with it, so that it builds up and changes each time round. It is held to full scale and its lows are taken out, so it can go to 100.
- *Freeze*: nothing new comes in, and what was there can be played for as long as you like. The matrix, a button or a pedal can switch it (`voice.sound.freeze`).
  The frozen sound itself is not saved: a performance saved with Freeze on is silent when it is loaded, until you turn Freeze off, let the other TG play, and freeze again.

**On two channels,** one player plays and another shapes it. **With [Drone](../../../docs/playing_together.md#a-drone) on,** the cloud goes on with no key down.

It is in mono, and 3 to 5 ms late at the soonest: a grain at a higher pitch, or a longer one, begins further back, so that it does not run into what is not yet played. A TG that is not there is silence, and so is the TG's own number with no feedback: *Cloud of TG 1* on TG 1 plays nothing. Each such TG takes 1 MB. In the other TG, what its effect sends, filter and compressor add is not heard.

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

To build a kernel with it:

```
SYNTH_CORE="dexed grain" qemu/build.sh      # or tools/build.sh, tools/build-hw-all.sh
```

| File | What |
|---|---|
| [`core.mk`](core.mk) | what to compile |
| [`lua/grain.lua`](lua/grain.lua) | the description, and the factory voices |
| [`lua/clips.lua`](lua/clips.lua) | the card's files, got ready step by step by [`src/lua/prepare.lua`](../../lua/prepare.lua); `synth.grain` |
| [`clip.cpp`](clip.cpp) | the sounds in memory: a file read, a shape computed, or the last seconds of another TG ([`audio/tap.h`](../../audio/tap.h)). What a WAV file says of itself is read by [`src/lua/wavhead.lua`](../../lua/wavhead.lua), its samples by [`audio/wavsamples.h`](../../audio/wavsamples.h), both the sampler's too |
| [`tonegenerator.cpp`](tonegenerator.cpp) | the grains: when each begins, and what it adds to a block. Envelopes and LFO 1 are [`audio/dx7notes.h`](../../audio/dx7notes.h); notes, pedals and glides the host's ([`audio/tgnotes.h`](../../audio/tgnotes.h)) |
| [`params.h`](params.h) | its parameters' numbers and names for the C++, made of the Lua at each build |
| [`coreapi.cpp`](coreapi.cpp) | the natives that [`clips.lua`](lua/clips.lua) uses |
| [`editor/`](editor/) | the patch editor's part: [`layout.json`](editor/layout.json), the order of its panel, and [`code.js`](editor/code.js), which gets a shape made |

Why it is so, and what it costs: [`notes/engines.md`](../../../notes/engines.md). Tests: [`tests/host/grain`](../../../tests/host/grain/) (with `RENDER=FILE.wav` the factory voices, to listen to), `SYNTH_CORE=grain tests/run-core.sh`
([`tests/core-grain.sh`](../../../tests/core-grain.sh)).
