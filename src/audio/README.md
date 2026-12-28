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
| [`tgnotes`](tgnotes.h) | the same with notes: which voice a key takes, pedals, mono, glides, tunings. Not the DX7's, whose engine has its own |
| [`beats`](beats.h) | the notes that the delay and the LFOs may be in time with |
| [`overdrive`](overdrive.h) (`.cpp`) | one channel of the overdrive: each TG's in the DX7's engine, and the drive on the whole mix |
| [`halfband`](halfband.h) | from twice the rate down to it, for a core that wants that, and up again |
| [`effect_mixer`](effect_mixer.hpp) | the TGs summed by gain and pan; also the sends |
| [`effect_platervbstereo`](effect_platervbstereo.h) and [`effect_plate`](effect_plate.h), which runs it at any rate, [`effect_dattorro`](effect_dattorro.h) | the two reverbs; [`effect_reverb`](effect_reverb.h) is the one that the route has, which plays either |
| [`effect_drive`](effect_drive.h), [`effect_phaser`](effect_phaser.h) | the overdrive and the phaser or flanger, first on the mix |
| [`effect_delay`](effect_delay.h), [`effect_chorus`](effect_chorus.h) | the delay and the chorus; the line of samples that these and others read is [`delayline`](delayline.h) |
| [`effect_eq`](effect_eq.h), [`effect_stereo`](effect_stereo.h), [`effect_compressor`](effect_compressor.h) | on the whole mix |
| [`effect_param`](effect_param.h) | how an effect describes its parameters: name, range, default, unit |
| [`mailbox`](mailbox.h) | values set on core 0, which the audio core takes at the start of a chunk |
| [`ramp`](ramp.h) | a gain that moves over a chunk, so that nothing clicks |
| [`recorder`](recorder.h) | the output copied to memory; [`wavsave`](wavsave.h) writes it as a WAV, [`eventlog`](eventlog.h) keeps the notes for the MIDI file beside it |
| [`venue_eq`](venue_eq.h) | the EQ for the room, after the recorder |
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
  ([`patch_editor/wasm/`](../../patch_editor/wasm/)), in the host tests and in [`tools/render/`](../../tools/render/).
- The host tests measure the sound of each effect ([`tests/README.md`](../../tests/README.md#host-tests)). Costs are in [`notes/performance.md`](../../notes/performance.md), recording in
  [`notes/recording.md`](../../notes/recording.md).
