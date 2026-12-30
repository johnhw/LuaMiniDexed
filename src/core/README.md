# The start, the synth and the screen

| File | What |
|---|---|
| [`main`](main.cpp) | locks the card, arms the boot guard, makes the kernel |
| [`kernel`](kernel.h) | the boot in order, then the main loop on core 0; resets, the hardware watchdog, when USB starts |
| [`circle_stdlib_app.h`](circle_stdlib_app.h) | what the kernel derives from: Circle's own start-up (log, timer, SD card), taken from circle-stdlib |
| [`config`](config.h) | the few settings that C++ reads, and their defaults if Lua cannot run |
| [`minidexed`](minidexed.h) | the synth on the Pi: owns the devices, the engine, the network; renders on cores 1 to 3; the sound output; the panics |
| [`synthengine`](synthengine.h) | the synth without the hardware: TGs, tunings, curves, mixing |
| [`tgparam.h`](tgparam.h) | the parameters of a TG, a row each |
| [`effects`](effects.h) | the effects and the route between them |
| [`recording`](recording.h) | a recording's memory, and its save a slice at a time |
| [`takewriter`](takewriter.h) | a recording written while it is played, by a task beside the main loop: from the recorder's loop to a file that is whole at any moment |
| [`savewriter`](savewriter.h) | a recording's file written with the sound muted, so that a power cut leaves what was written |
| [`takenote`](takenote.h) | the note on the card that names the recording being written, for the next start |
| [`driftresampler.h`](driftresampler.h) | the sound for a second output, whose clock differs from the first's |
| [`secondoutput`](secondoutput.h) | the sound to HDMI or a USB audio interface as well: the chunk resampled into its queue |
| [`userinterface`](userinterface.h) | the text display: opened and written as Lua says |
| [`encoder`](encoder.h) | the rotary encoders, turned into events for Lua |
| [`screenconsole`](screenconsole.h) | the HDMI text screen: panes of cells, and the log |
| [`screeninfo.h`](screeninfo.h) | the screen's types that Lua shares |
| [`consolefont`](consolefont.h), [`cp437.h`](cp437.h) | the screen's font and its characters, made by [`tools/psf2c.py`](../../tools/psf2c.py) and [`tools/cp437.py`](../../tools/cp437.py); the font's licence is [`consolefont-OFL.txt`](consolefont-OFL.txt) |

`CKernel` owns `CMiniDexed`, which owns `CSynthEngine`, which owns the TGs (each a [`CTG`](../audio/tg.h) of one of the synth cores:
[`cores/`](../cores/README.md)) and `CEffects`. Lua reaches each through [`lua_support/`](../lua_support/).

## Before a change

- **Little here decides anything.** What a display shows, what an encoder does, when to record: Lua's. A setting is read here
  only if C++ needs it itself (`CONFIG_FIELDS`), and its default is made from `config.lua`'s ([`fromlua.h`](fromlua.h), by [`tools/generate.lua`](../../tools/generate.lua)).
- **`synthengine` and `effects` are compiled for the browser too** ([`patch_editor/wasm/`](../../patch_editor/wasm/)): no more of Circle there than a spin lock.
- **A row in `tgparam.h`** has the name of its setting in [`perffile.lua`](../lua/perffile.lua), and the same range and default.
- **The order in `CKernel::Initialize` and of its members matters.** A halt here restarts the Pi, and too many make a safe boot
  ([`notes/design.md`](../../notes/design.md#robustness), Robustness).
- The screen has a note of its own: [`notes/hdmi.md`](../../notes/hdmi.md).
