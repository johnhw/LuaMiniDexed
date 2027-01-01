# The sound, for every synth core

What the engine ([`synthengine.h`](../core/synthengine.h)) builds the sound from, apart from how a TG makes its own: that is the
synth core's ([`cores/`](../cores/README.md)). Each class is one part. The engine, the effects' route
([`effects.h`](../core/effects.h)) and the output ([`minidexed.h`](../core/minidexed.h)) put them together.

## In order, for one chunk

| File | What |
|---|---|
| [`curves`](curves.h) | parameters that follow a table of points, moved once a chunk; the modulation matrix uses them too |
| [`tg.h`](tg.h) | a TG's synth as the engine sees it, whichever core's it is |
| [`tgevents`](tgevents.h) | a TG's queue of notes and controls, from core 0 to the core that renders it |
| [`tgbase`](tgbase.h) | what a core's `CToneGenerator` derives from: the queue, and the voice's parameters by number |
| [`notemod`](notemod.h) | envelopes, LFOs and routes that move the parameters of each note by itself, for a core that asks ([`cores/api.md`](../cores/api.md#what-moves-each-note)) |
| [`dx7notes`](dx7notes.h), [`dx7tables`](dx7tables.h) | the same with a DX7's envelopes, scaling by the key and LFO, for a core whose description says `envelopes = "dx7"`; and the DX7's tables of them, which the DX7 itself plays by |
| [`tgnotes`](tgnotes.h) | the same with notes: which voice a key takes, pedals, mono, glides, tunings. Not the DX7's, whose engine has its own |
| [`sources.sh`](sources.sh) | which of these files whoever compiles a TG's or the engine's sound needs: one list, for the Makefile, the editor's engine and the tests |
| [`tgtone`](tgtone.h) | the DX7's filter and compressor, for all the notes of a TG of any other core, which `tgnotes` puts them through |
| [`tgfilter`](tgfilter.h), [`tgcompressor`](tgcompressor.h) | those themselves, which the DX7's engine has too |
| [`arctan`](arctan.h) | the arctangent of the classic filter, for one side or two at once |
| [`tap`](tap.h) | what a TG played in the chunk before, for another that makes its sound of it |
| [`beats`](beats.h) | the notes that the delay and the LFOs may be in time with |
| [`overdrive`](overdrive.h) (`.cpp`) | one channel of the overdrive: each TG's in the DX7's engine, and the drive on the whole mix |
| [`sums`](sums.h) | what several synths reckon with: decibels, random numbers, four numbers at once |
| [`halfband`](halfband.h) | the way down from an oversampled TG, 2 to 32 times the rate, every core's (`tgnotes.h` and the DX7's engine use it); and from twice the rate and up again, for the plate. Down, two sounds take the time of one (`DownTwo`; what it does, in plain lines, is `DownPlain`) |
| [`wavsamples`](wavsamples.h) | a sample as a WAV file has it, 8 to 32 bits or a float, in 16 bits: the sampler's and the granular synth's |
| [`effect_mixer`](effect_mixer.hpp) | the TGs summed by gain and pan; also the sends |
| [`effect_platervbstereo`](effect_platervbstereo.h) and [`effect_plate`](effect_plate.h), which runs it at any rate, [`effect_dattorro`](effect_dattorro.h) | the two reverbs; [`effect_reverb`](effect_reverb.h) is the one that the route has, which plays either |
| [`effect_drive`](effect_drive.h), [`effect_phaser`](effect_phaser.h) | the overdrive and the phaser or flanger, first on the mix |
| [`effect_delay`](effect_delay.h), [`effect_chorus`](effect_chorus.h) | the delay and the chorus; the line of samples that these and others read is [`delayline`](delayline.h) |
| [`effect_eq`](effect_eq.h), [`effect_stereo`](effect_stereo.h), [`effect_compressor`](effect_compressor.h) | on the whole mix |
| [`effect_param`](effect_param.h) | how an effect describes its parameters: name, range, default, unit |
| [`mailbox`](mailbox.h) | values set on core 0, which the audio core takes at the start of a chunk |
| [`shared`](shared.h) | a word that two cores share with no lock |
| [`ramp`](ramp.h) | a gain that moves over a chunk, so that nothing clicks; an effect's input brought in after it is cleared (`CFadeIn`) |
| [`recorder`](recorder.h) | the output copied to memory; [`wavsave`](wavsave.h) writes it as a WAV, [`eventlog`](eventlog.h) keeps the notes for the MIDI file beside it |
| [`venue_eq`](venue_eq.h) | the EQ for the room, after the recorder |
| [`click`](click.h) | short beeps after both, for a metronome: no recording has them |
| [`nullsoundbasedevice`](nullsoundbasedevice.h) | a sound device that plays nothing, for QEMU |
| [`usbsound`](usbsound.h) | sound to a USB audio interface beside the sound device: the queue, and our driver for one ([`notes/usb-audio.md`](../../notes/usb-audio.md)) |
| [`usbaudioformat`](usbaudioformat.h) | what such an interface's descriptors say |
| [`dsp/`](dsp/) | the loops over samples that all of these use |

## Before a change

- **This runs on the audio cores, against the clock.** No memory taken, no log, no lock held for work
  ([`notes/coding.md`](../../notes/coding.md#concurrency), Concurrency). Each header says which core calls what.
- **An effect's parameter is a row in its class's table.** Settings, menus, MIDI learn and the patch editor are made from it:
  run [`tools/generate.lua`](../../tools/generate.lua) after a change. A default or a range that was released is a promise.
- **Most of it also runs elsewhere,** so it uses no more of Circle than a spin lock: in the browser
  ([`patch_editor/wasm/`](../../patch_editor/wasm/)), in the host tests and in the simulated Pi.
- The host tests measure the sound of each effect ([`tests/README.md`](../../tests/README.md#host-tests)). Costs are in [`notes/performance.md`](../../notes/performance.md), recording in
  [`notes/recording.md`](../../notes/recording.md).

## Adding an effect

What one more effect on the route takes, with [`effect_phaser`](effect_phaser.h) as the example. The lists of effects elsewhere
(menus, settings, the patch editor's engine, the tests' lists) are made from these steps, and need no edit.

1. **The class:** `effect_NAME.h` and `.cpp` here (the kernel's Makefile takes every `effect_*.cpp`). An insert (`CInsert`) changes
   a bus in place; a return (`CReturn`) adds what it makes to another, as the reverb and the delay. Its parameters are the rows of
   its table (`EFFECT_ROW`, [`effect_param.h`](effect_param.h)), each with its range, default and a line saying what it does.
   - `IsOff` when it changes nothing, so that the route skips it; `IsSet` when its settings would change the sound.
   - `Clear` empties its lines and filters; bring the input in again with a `CFadeIn` ([`ramp`](ramp.h)), and glide the
     parameters that move a delay or a filter, so that nothing clicks.
   - A parameter that changes what the effect is (a type) goes by `IsChanging`: the route fades it out, clears it, and in again.
2. **The route:** in [`effects.h`](../core/effects.h), its header included and `EffectNAME` before `EffectUnknown`; in
   [`effects.cpp`](../core/effects.cpp), its row of the table (name, its settings' section, whether it is on the route and
   changes a bus in place) and its constructor.
3. **Lua:** its place in [`fx.lua`](../lua/fx.lua)'s `DefaultRoute`, where the sound goes through it (the Effects menu has that
   order, and the route's length follows); `fx.When` for a parameter that does something only with one type; its section in
   [`configschema.lua`](../lua/configschema.lua). Then [`tools/generate.lua`](../../tools/generate.lua) (the settings, `fxparams`,
   the docs' tables).
4. **The patch editor:** its panel in [`layout.json`](../../patch_editor/site/layout.json) (`when`, as `fx.When`), and the engine
   built again ([`wasm/build.sh`](../../patch_editor/wasm/build.sh)): light fails while it is older than its sources.
5. **Tests:** its row in [`effects-test.cpp`](../../tests/host/effects/effects-test.cpp)'s `Heard` (a setting it is heard with;
   the test fails for an effect that has none), and a host test of its own sound in `tests/host/NAME/`, with its row in
   [`tests/README.md`](../../tests/README.md#host-tests).
6. **Docs:** its section in [`docs/configuring.md`](../../docs/configuring.md#effects), and a line in
   [`docs/changes.md`](../../docs/changes.md). A new effect is a feature: review it as [`notes/feature-review.md`](../../notes/feature-review.md) says.
