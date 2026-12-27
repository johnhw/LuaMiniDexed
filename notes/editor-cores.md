# The patch editor for every synth: the plan

> **Read it** before you give a synth core an editor, or change what the page makes of a description. The editor as a whole: [`patch_editor.md`](patch_editor.md).
> **State:** built for all four: `square`, `pad`, `sid` and `sampler`. Files dropped on the page are for later.
> **In short:** a synth's editor is made of its description in `src/cores/NAME/lua/`; only what a description cannot say, and an order of its own, are files in its `editor/`. No file outside its folder names it. If a core needs a line elsewhere, the framework is wrong, not the core.
> Every synth with a description is there; a TG of one that is not is kept as files have it, silent. Each test is a loop over the synths there are.

[What is built](#what-is-built) says how it came out. The rest is the plan as it was written on 27 December 2026, from reading; what is guessed is said.

## What is built

| Part | Where |
|---|---|
| the description as JSON, by the function that makes the live page's | [`describe.lua`](../src/lua/describe.lua), [`export-editor-schema.lua`](../tools/export-editor-schema.lua), [`site/cores/`](../patch_editor/site/cores/) |
| which synth a TG plays; one made of its description; the DX7 | [`core.js`](../patch_editor/site/js/core/core.js), [`described.js`](../patch_editor/site/js/core/described.js), [`dexed.js`](../patch_editor/site/js/core/dexed/dexed.js) |
| the panel from the rows; the envelopes, LFOs and routes, the live page's too | [`panel.js`](../patch_editor/site/js/ui/panel.js), [`adsr.js`](../patch_editor/site/js/ui/adsr.js), [`lfo.js`](../patch_editor/site/js/ui/lfo.js), [`routes.js`](../patch_editor/site/js/ui/routes.js) |
| what a voice only names, got ready beside the sound (`prepare.lua`'s part) | [`prepare.js`](../patch_editor/site/js/prepare.js), and the core's [`editor/code.js`](../src/cores/pad/editor/code.js) |
| a core's own order, and a filter's curve of its own | [`editor/layout.json`](../src/cores/pad/editor/layout.json), [`curve.js`](../patch_editor/site/js/ui/curve.js) with [`sid/editor/code.js`](../src/cores/sid/editor/code.js); both files: [`api.md`](../src/cores/api.md#the-patch-editors-part) |
| the engine with every synth offered: what to compile is each `core.mk`'s word | [`engine.cpp`](../patch_editor/wasm/engine.cpp), [`build.sh`](../patch_editor/wasm/build.sh), [`coremk.sh`](../patch_editor/wasm/coremk.sh) |
| the tests, each a loop over the synths there are | [`cores.test.mjs`](../patch_editor/tests/cores.test.mjs), [`page.test.mjs`](../patch_editor/tests/page.test.mjs), [`editor-core-vectors.lua`](../tools/editor-core-vectors.lua) |

Where it differs from the plan below:

- **Which synths are offered:** all that have a description. Not those that are no `draft`, as planned: the square is one, and was the first wanted.
- **In the edit, a voice is in `voice_data` whichever synth it is of,** and the voices that a TG had on others are in `sounds.NAME`, which no file has. So the picker, Compare, copy and undo needed no change. Files have it in `core.NAME`, as the Pi's do.
- **A kernel without the synth does not leave the TG silent:** it plays a DX7 voice there. The page says so, asks the Pi what it has before it sends, and sends nothing without a yes.
- **The live page and the editor share the cards, the drawings and the routes,** not every control: the live page's wait for the Pi's values, and it has the description's order, not `layout.json`'s.
- **A second file for a core, `code.js`,** where the plan has `widgets.js`: a core whose text names a wave or a font must say how that is made, which on the Pi is Lua. The golden vectors hold the one to the other. It has the core's own drawing too, the SID's filter, which takes the cutoff in Hz from the engine (`md_sid_cutoff`) and the rest from reSID's
  equations, as [`resid-render.diff`](../src/cores/sid/patches/resid-render.diff) solves them: a test sends noise through the filter and past it, and finds the curve right to 0.4 dB but deep in a notch.
- **An envelope is drawn by its form,** which is known by its rows' names ([`envelopes.js`](../patch_editor/site/js/ui/envelopes.js)): another form is a line there and its drawing.
- **A voice whose file is not here plays what the Pi plays when a file is missing** (the pad: a plain saw), not silence, and the panel says so under the file's name. So its filter, envelopes and routes can still be heard as they are edited. The name is kept.
- **The wave is made in the audio thread,** 0.7 ms of each quantum of 2.7, so that the page never waits, and the old one plays on until it is there: about 0.4 s from the last move of a slider. A thread of its own would have to hand over 5 MB.
- **The voices kept and the banks** are each synth's own list.

- **The sampler's banks are not in its description, but that is so on a card alone.** In the browser it has the built-in one, which the description has. A file that names a bank of the card's plays the voice of that number from the built-in bank, says so, and has
  its bank again when it is written, as long as the voice is not changed. (Before, for any synth, the bank was lost.) A font's name is kept as a pad's sample is, and the built-in font plays the preset nearest to its number, as on the Pi.
- **The built-in font is a file of the page's,** 0.5 MB, which the first TG that plays a sampler fetches. To the engine it is a font on a card: the core's own natives open it, from a stand-in for FatFs that has the files it was given. `editor/files.txt` says what makes it, `editor/builtin.cpp`
  takes the place of the kernel's font, and the TG is silent until it has come. A worklet can fetch nothing, so it asks the page.
- **What the four have in common is written once:** [`rows.js`](../patch_editor/site/js/ui/rows.js) (a row as a control) and [`shapes.js`](../patch_editor/site/js/ui/shapes.js) (what is drawn by its rows' shape) serve the editor and the live page, [`graph.js`](../patch_editor/site/js/ui/graph.js) all drawings, the DX7's too. Which fact
  goes where: [`guide.md`](../src/cores/guide.md#its-patch-editor). Left apart: the live page's waiting for the Pi's values, and its voice picker, which asks the Pi for the names; the lines for the EGs, LFOs and routes in two `layout.json`s, which are those synths' own order.

**Measured** on one thread of a 4 GHz i7-6700K with other work running, so at the least. The engine went from 236 KB to 256 with the square, 303 with the pad, 366 with the SID and 419 with the sampler (162 as it is sent, compressed).

| 16 notes a TG, every effect | 4 TGs | 8 TGs |
|---|---|---|
| DX7 | 9 times real time | 6 to 7 |
| `square` | 30 | 12 to 30 |
| `pad` | 3.1 | 1.6 |
| `sid` | 4.4 | 1.5 |
| `sampler` | 10 | 4.9 |

So eight pads or SIDs with 16 notes each are near what a common computer can do, and past a slow one: it crackles, as nothing takes notes away here (the Pi has its CPU guard). The worklet times its own work, and
over 85% of the time there is a line on the page says so, until it is under 60%. WebAssembly's SIMD gave 18% in all, and would keep out browsers of before
2023: not used. A pad's wave takes 55 ms of work. The DX7's samples are the same bit for bit as before, over 28 of its 29 waves and every effect; the noise wave's seed is an address.

## The aim, and how it is judged

A synth core described in `src/cores/NAME/lua/NAME.lua` has menus, files, undo, MIDI learn and modulation with nothing more written. It should have an **editor** in the same way:

| To have | Is written |
|---|---|
| all its parameters edited, heard, saved, sent and undone | **nothing** |
| them in a better order, and named groups | a layout, data only |
| a drawing or a control of its own | one small module |

**The test of it:** `tools/new-core.sh reed "Reed"`, then the two build commands, and the editor plays and edits a Reed, with its factory voices, and every test of the editor passes for it. That is itself a
test, run by CI: no core may need a line in a file that is not its own. If it does, the framework is wrong, not the core.

## What is there already

- **The description** ([`api.md`](../src/cores/api.md)) has each parameter's path, kind, range, default, choices, unit, step and help, in groups; [`corespec.lua`](../src/lua/corespec.lua) reads, checks and writes voices by it, and gives the
  value the engine takes (`to_engine`). The factory voices are in it.
- **The engine's side is the same for all:** `CTG` ([`src/audio/tg.h`](../src/audio/tg.h)) has `LoadVoiceParams`, `SetVoiceParam` and `GetVoiceParam` by number, and `CSynthEngine::SetCore` gives a TG its synth. The browser compiles that very engine.
- **The live page is made of rows** that the Pi sends in this form ([`remote.lua`](../src/lua/remote.lua)), with the editor's own controls (`sliderSpec`, [`remote.js`](../patch_editor/site/js/remote.js)).
- **The editor has a seam:** all that is the DX7's is behind [`core.js`](../patch_editor/site/js/core/core.js), some ten functions.

**What stands in the way:** that seam has one core in it, chosen at the start, not one for each TG. The schema, the layout, the C API and the build name the DX7. And five things that the Pi does by Lua for any core have no JavaScript.

## The design

### One description, one form of it

`tools/export-editor-schema.lua` writes, for each core that is no draft, `site/cores/NAME.json`: **the same groups and rows as `remote.lua` sends**, the host's own rows for each note
(envelopes, LFOs, routes) among them, and the factory voices. It is made by the same function, moved out of `remote.lua` to a module that needs no kernel. So the live page, the
editor and any program that asks a Pi have one form to know, and one place where a new kind of row is added.

`schema.json` keeps what is no core's (a TG's settings, the performance, responses, SysEx) and the list of cores.

### One interface in JavaScript, two makers of it

`site/js/core/core.js` becomes the registry: `coreOf(tg)`. Every caller asks it with the TG, none keeps a core.

| | `described.js` (new): any core, from its JSON | `dexed/` (today's files): the DX7 |
|---|---|---|
| a voice | `{ name, PATH = value }`, nested as in files | the voice table of six operators |
| read, checked, written, what is not known kept | as `corespec.lua` | as `patch.lua` |
| to the engine | all values as one array, or one that changed | bytes, extensions, wave tables |
| its voices | the factory banks; voices exported and imported as JSON | `.syx`, the library |
| widgets, layout | made from its rows; its own over them | its own |

The DX7 stays the exception, as `bare` is in the description, and gains nothing and loses nothing: its files, vectors and sound are the same byte for byte at every stage.
**A third maker is a sign that something is missing in the description.**

### One C API

`wasm/engine.cpp` gains, for any core: the cores by number and name, a TG's core set, a core's parameters counted and named, a whole voice loaded, one parameter set, and a TG setting of the core's own. `core_dexed.cpp` stays for the DX7's bytes. As
on the Pi, **the names are compared at the start**: a description that is not the engine's is said, and that core is not offered.

All cores are in one engine, as a performance may have several. The build takes the list from `src/cores/` (all but drafts), and what to compile from each `core.mk`, not from a list of its own.
Today's engine is 236 KB; the SID's and the sampler's are to be measured. The sampler's built-in font (0.5 MB) is fetched when a TG first plays a sampler, not with the page.

### A panel made from the rows

`ui/panel.js` makes a synth's part of the page, and **the live page uses it too**, so that neither can do what the other cannot. In order, the first that fits:

1. **By shape,** with no word from the core: a group with a count is a card for each (Osc 1 to 3); rows named `attack`, `decay`, `sustain`, `release` in a group are an envelope that can be dragged; the host's LFOs are drawn, and its routes a table
   (`matrix.js` has one). A switch, a choice and a number are the controls there are.
2. **By the core's layout,** if it has one: `src/cores/NAME/editor/layout.json`, in the form of [`layout.json`](../patch_editor/site/layout.json) (order, titles, rows, `when`). What it does not place comes in "Other", so a new parameter is never out of sight.
3. **By the core's own module,** if it has one: `src/cores/NAME/editor/widgets.js`, which may give widgets by name, and how a value reads (what `looks` is on the Pi). It gets a value to read and a function to set it; it cannot reach the page, the engine or another core.

These two files lie beside the core, not in the editor: the core's folder is whole, and its author looks in one place. The build copies them into `site/cores/NAME/`.

### Texts that name a file

The sampler's font and the pad's sample are files on the Pi's card. **At first** they are shown, changed among the built-in ones, and kept in the file; a TG whose file the browser has not says so. **Later** a file can be
dropped on the page: the core's own code makes the sound of it as on the Pi, in steps (`prepare.lua`'s part, written once for both). Nothing is sent to the card.

## The stages

Each is a commit or a few, with the editor whole after each.

### 1. The description, and proof that JavaScript reads it as Lua does

- `describe.lua` out of `remote.lua`; `site/cores/NAME.json` by [`tools/generate.lua`](../tools/generate.lua); [`generated.sh`](../tests/host/generated.sh) fails when one is old.
- `described.js`, with no page: a new voice, reading, checking, writing, what is not understood, the values for the engine.
- **Golden vectors for every core by one loop** (`tools/editor-vectors.lua`): each factory voice, each parameter at both ends and past them, 200 random voices, and damaged ones; what Lua makes of each, and the array for the engine. A new core has them by being there.

*Done when* all of them agree for the SID, pad, sampler and square, and the live page works as before against a Pi's kernel in QEMU.

### 2. The engine with every core

- The C API above; the build from the cores' `core.mk`. The SID's code came through other compilers in the host tests, so I expect no great trouble; the pad's and sampler's memory (`CArena`) and their steps need a stand-in, which [`tests/host/synths`](../tests/host/synths/) has.
- **Test for every core:** each factory voice plays through the wasm, is not silent, and gives the same samples as the same code on this computer within rounding.
- Measured: the size, and how many TGs of each a browser plays in time. If the SID is too heavy for eight TGs, the page says so; it does not play them worse without a word.

### 3. A core for each TG

- `coreOf(tg)` through `editor.js`, `perffile.js`, `sound.js`, `files.js`, `loudness.js` and `render.js`: a refactoring with the DX7 alone, no change to see.
- Then the registry has them all: the choice of synth in a TG's tab, one step of undo, the voice it had coming back as on the Pi; files with several synths read, played, saved.
- **Test:** the round trips that the DX7 has, for each core: file to editor to file; to a Pi and back; undo and redo at random against a model ([`bug-hunt.md`](bug-hunt.md): laws, not crashes). Every vector of the DX7 unchanged.

### 4. The panel

- `ui/panel.js`, first in the live page, where it can be compared with what is there, then in the editor. The envelope, the LFO and the routes.
- Factory voices in the voice picker; Randomize, copy and paste, Compare and Match levels for any core, as they need only the interface.
- By eye, in the three layouts and at 393 px: pictures to the user.

*Here every core has an editor.* The rest is making it better and keeping it easy.

### 5. The tooling, and the test of the aim

- **One command,** `tools/editor.sh`, makes all that is made (schemas, copies, engine) and says in words what is missing; `--check` for CI.
- [`new-core.sh`](../tools/new-core.sh) needs no change. The **Reed test** (above) is written, and run by CI where Emscripten is.
- [`quickstart.md`](../src/cores/quickstart.md) gets "5. Its editor", ten lines; [`api.md`](../src/cores/api.md) the two files a core may have; [`guide.md`](../src/cores/guide.md) when a layout or a widget is worth writing.
- **What a core may need and the description lacks** is found here: each such thing is put into the description, for the Pi's menus as well, or left out.

### 6. The SID, as the first to use what is optional

A layout, and one widget: the filter's three switches and its curve for the two chips. The waves as buttons need nothing (they are a sum of the chip's bits: any of three together, or noise; that took a small control, [`bits.js`](../patch_editor/site/js/ui/bits.js)). It shows whether steps 2 and 3 of the panel are enough; how it looks is the user's to say.

### Later

Files dropped on the page (sampler, pad). A library of voices for the described cores. The sampler's and the pad's own drawings.

## Rules that keep it mechanical

- **No name of a core outside its folder,** but in the registry's one line for the DX7. A test greps for them.
- **No list of cores by hand:** build, export, vectors and tests all go by `src/cores/`.
- A fact is in the description, or it is not known. JavaScript never says a range, a default or a choice.
- What the Pi does in Lua and the page again in JavaScript has a vector for every core, by the loop.
- A core whose editor part fails is shown as today, kept and silent, with a word. It never stops the page, or another synth's TG.

## What could go wrong

- **The kernel may not have the synth:** releases have the DX7 alone. The page asks the Pi what it has before it sends, says which TGs will be silent, and sends nothing without a yes. A page opened with no Pi says once, at the choice, that the synth needs a kernel with it.
- **Stage 3 touches the heart of the editor.** That is why it is done first with one core, and the DX7's vectors decide.
- **The engine's size and speed** are guesses until stage 2: a fifth core in a page on a phone may be too much. Then an engine for each core is loaded when it is needed, at the price of performances that mix them.
- **Automatic panels are plain.** They are to be complete and right; a layout file is what makes one good.
- **Licences:** reSID is GPL, as the engine is already; what else is added is to be looked at in stage 2.

## How much work

A guess: stages 1 to 5 are a day or two of an agent's work, 3 and 4 the most of it, with looks from the user at the end of 4. Stage 6 is a few hours and the user's taste. After that a new core's editor costs its author
nothing, an hour for a layout, and what they like for a drawing.
