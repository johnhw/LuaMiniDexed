# Synth cores: questions and warnings

For whoever writes one. The [quickstart](quickstart.md) and the [guide](guide.md) come first; the exact rules are in [`api.md`](api.md).

## The eight that hurt

1. **A released path, kind or default can never change.** It would change the sound of voices on cards you will never see. While the core is a `draft` it is free: use that time.
2. **`Render` and all that is called under the lock take no memory, read no file, write no log and wait for nothing.** One `malloc` is a gap in the sound of all TGs, on the day the heap is busy.
3. **Every value is checked in `OnVoiceParam`,** before it is an index, a loop's end or a divisor. A file from a newer version, a curve or a script may send any number.
4. **Every gain is ramped over the block.** A step is a click, and the host cannot take it away afterwards.
5. **Every note ends:** `End (i)`, at a level that is reached for certain. If not, a TG runs full of notes that nobody hears.
6. **No sample is ever NaN or infinite.** The host silences that TG and clears it (`ClearSound`), but a filter that has blown up once will do it again.
7. **No state is shared between TGs.** Two render at the same moment. `static` in a function is state.
8. **Two or three µs a note a block is good, ten is a lot.** Measured on a Pi, not on a PC.

## Building

**`'ParamDepth' was not declared in this scope`.** The Lua has no parameter of that name: the numbers are made from it, in `params.h` (`env.depth` is `ParamEnvDepth`). A row with `made = true` has none. **`params.h: No such file`:** it is made by a build, by `tools/hear/hear.sh`, or by `luajit tools/generate.lua`.

**`undefined reference to pad::Info`.** `SYNTH_CORE (pad)` is not at the end of `tonegenerator.cpp`, or it is outside the namespace.

**`SYNTH_CORE=pads: no such core`.** The name is that of the folder in `src/cores/`, and the folder needs a `core.mk`.

**`undefined reference` to something of your own.** The file is not in `core.mk`. Its paths are from `src/`: `cores/pad/wave.o`.

**A mistake in the description stops the build.** That is on purpose: the message has the file, the row and what is wrong. A field that does not exist is a mistake as well, so a typing error cannot pass for an optional field.

**Do I have to build everything again to change a label?** No. Put your `pad.lua` into `SD:/lua/` on the card: it is used in place of the kernel's. Labels, `init`, banks, CCs and how far the knobs go can be tried so. What a value means cannot: for that the
kernel's is used, and Problems says why.

**Several cores in one kernel: does it get too big?** All five that are here fit. The build stops if the kernel is over its size.

## Sound

**It clicks when I play many notes.** A note that is given up gets one block more, with `m_Note[i].fGain` at 0. If you use that gain without a ramp, or not at all, it is cut off. The same in `StartNote`: with `bIdle` false the note still sounds, so do not
set its envelope and phase to 0.

**It clicks when I move a knob.** A value that changes the sound in a step has to be ramped over the block in your render: the cutoff, the level, the width. If that cannot be done, `move = "step"` or `"no"` keeps routes away from it.

**A note is out of tune, or the bend does nothing.** Take the pitch from `NotePitch (i, SharedPitch (), nFrames)` in each block, not from the key as the note starts. It has the tuning, the glide, the detune and the bend in it.

**The mod wheel does nothing.** `controllers` in the description names what the switches mean, and the render has to read `Sourced (SourcePitch)` and the others. The matrix works without either.

**It is silent.** In this order: `tools/hear/hear.sh` (is the core silent, or something around it?); are all values 0, as from names that do not match?; does `End ()` come at once, because the envelope starts at 0 and is tested before it rises?; is `GetLevel` 0? The CPU guard gives up the quietest notes
first.

**A route does nothing.** Is `NoteParams (i)` read for that parameter, or still `m_fParam`? Is it asked for once a block? A second call moves the note's envelopes on twice.

**The sanitiser stops in `LoadVoiceParams`.** With the host's envelopes and routes there are more values than your own. In the constructor say `LoadDefaults ()`; an array of your own is `float V[VoiceParams]`, not `[ParamCount]`.

**It is much louder than the others.** One note at full velocity should peak at about -18 dB. The level of a voice is a parameter, the level of a synth is a constant.

**How do I get to know the tempo?** The LFOs of each note follow it (`sync`), and so do the matrix's. In the class, `CBeat::Now ()` is the beat at the start of the chunk ([`audio/notemod.h`](../audio/notemod.h)). Steps in a voice are not built ([`notes/open.md`](../../notes/open.md#synth-cores)).

## Voices, files, menus

**May I rename a parameter?** Its `label`, always. Its path only while the core is a `draft`. After that, a new meaning is a new path, and the old one stays.

**May I widen a range? Add a choice?** Yes to both, never the other way. A CC spreads over the whole range, so its steps move: that goes in the release notes. New choices go at the end of the list, as the class and learnt CCs know them by their place.

**I want new voices to begin with another value.** That is `init`. The default is what old files mean.

**May a factory voice change?** It may, and so may its place. But a program change that somebody's song sends then plays something else, so add at the end of the bank.

**What happens to a voice with a parameter that my version does not know?** It is kept with the voice, said once in Problems, and written back when it is saved. Nothing has to be done for it.

**Can a voice have a list in it (steps, drawbars)?** Not yet. Write them as single parameters in a group: `{ group = "step", count = 16, ... }`.

**How do I hide a parameter that does nothing in some mode?** You cannot, on purpose: say it in `doc`, and let the value do nothing.

**Where are the menus made?** From the order of the rows and groups in the description. If something is in the wrong place, move the row.

## Notes, time and memory

**Which processor core am I on?** The render is on core 1, 2 or 3, and a TG may be on another in each chunk. `OnVoiceParam`, `StartNote` and the other `On...` functions may be on core 0 or on the one that renders, always under the TG's lock, so never two at
once for one TG. Natives and Lua are on core 0.

**May I use a `static` table?** To read, yes. Fill it in one go before any TG plays: in the constructor of the first, for a few ms at the most.

**May I take the lock myself?** `this->Locked ([&] { ... })`, on core 0, for a change that must not be seen half done. Not in what the host already calls under it (`On...`, `StartNote`, `RenderBlock`): that waits for itself, for ever.

**How do I load a file?** With `lists` and `prepare.lua`, in steps, before the voice comes to the class ([the guide](guide.md#files-and-what-takes-long)). Never in `OnVoiceParam`, and never in `Render`.

**When may I free what a note sounds with?** When no TG has it in its voice and no note still plays it. Your `close` looks (`ForEach`) and says false until then.

**How much memory is there?** A Pi with 1 GB has over 600 MB for large things, one with 512 MB far less ([`notes/memory.md`](../../notes/memory.md)). Your class is made once for each TG that uses it: keep it under a MB. `CArena::Large ()` says when it is full, and the TG has to play on.

**Does `delete` ever run on my class?** Not in the kernel: a TG keeps the synths that it has played. The host tests do delete it, so that lost memory shows.

## Beside other synths

**Does my core have to know that there are others?** No. Keep your C++ in your namespace and your Lua modules' names your own.

**Can a voice of mine be turned into one of another synth's?** No. The host does not compare what parameters mean.

**A TG was given my synth while its notes played.** Yours begins with no notes, and with the pedals and wheels as they are. The other's fade out in one chunk.

**A performance uses my synth, and the kernel does not have it.** The TG plays the DX7, Problems says so, and a save keeps your table as it was.

## Trouble in the kernel

**It hangs after "Lua main started".** A loop in the render that never ends holds the lock, and the main loop waits for it. [`tests/run-core.sh`](../../tests/run-core.sh) shows the last line of the log. Try the same voice in the host test, where a debugger works.

**The sound has gaps on the Pi, and only there.** It takes too long. [`chunkbench.lua`](../../tests/hw/chunkbench.lua) says which voices. Look for an `expf` in the inner loop, a table that is too big for the cache, a loop whose length a parameter decides.

**Notes come late while voices load.** Something takes more than 2 ms in the main loop: a file read in one go, a table worked out in `OnVoiceParam`. [`notelag.lua`](../../tests/hw/notelag.lua) measures it.

**Problems says something with my file's name.** The host caught an error in your Lua and went on without that part ([what happens to each](api.md#when-something-fails)). The whole error is in the log.
