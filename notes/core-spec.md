# A synth core described by data (proposed)

A review of the `divorce` branch (`notes/divorce.md`) against this aim: a core is **one Lua file
that says what it is and what it can do**, with its own private Lua and C++ behind it, so that a
core or the host can be upgraded without the other. **Nothing here is built yet**; what was
tried is under "The trial".

## What the branch has now

The partition holds, but its interface is code, not data. `core.lua` is 9 fields of data and 8
functions; the functions add 17 more to `synth`, and the class has about 25 members.

| # | Found | Why it matters |
|---|---|---|
| 1 | **No version anywhere:** not of the interface, the core, or the voices a performance holds | nothing can tell an old core from a new one, or adapt it |
| 2 | **A performance does not say which core it is for.** Tried: a DX7 performance read by `square` and saved has lost its DX7 voice and cutoff. The voice is now a square one, still named "E.PIANO 1", and only the cutoff got a warning | work is lost without a word |
| 3 | **A parameter is written down two to four times:** `coreparams.h`, `TGRows`, menus, looks; a voice's in a C++ enum, natives and Lua | they can disagree; adding one is four edits |
| 4 | **A core edits the host's tables by the text on the screen:** `M.insert(Menus.tg, "Detune", ...)`, and `after = "detune"` | a menu item renamed in the host moves the core's items to the end, with no error |
| 5 | **The host still knows operators:** `op%d` in `layout.lua`, `menu.lua` and `modmatrix.lua`, and "OP" in a header | a SID's three oscillators cannot share one menu. `cores-test.sh` looks for modules and classes, so it misses this |
| 6 | **A core uses any of the host's modules:** the DX7's use 12 (`hooks`, `scripts`, `trace`, `config`, ...), and `synth`'s inside | every one of them is the interface, without saying so |
| 7 | **Every member of the class must be there:** `square` has four that do nothing | one more call in the host breaks every core |
| 8 | **Private files are not private:** a core's Lua modules share the host's names, and its folder is first in the include path | a core's `config.h` would be taken for the host's in `midi/`; its `util.lua` would clash |
| 9 | Still the DX7's in the host: `engine.type`, `sound.compressor`, `midi.headerless_sysex_voices`, the controllers' three switches | known (`cores/README.md`) |

## The proposal

```
cores/sid/
  core.lua       the interface: data only
  lua/           private modules, required as "core.NAME"
  *.cpp, *.h     private sources; core.mk only if it needs flags or other sources
```

**`core.lua` has no functions and requires nothing.** So the kernel, the build, the host tests and
the patch editor's export all read the same file. A row is the one the settings and performances
have already: `{ path, kind, default, min =, max =, choices =, doc = }`.

```lua
return {
  api = 1,                                      -- the interface it was written to
  name = "sid", version = 3, label = "Quad SID",        -- version: of what it saves
  needs = { "voice.groups" },                   -- what the host must have, by name

  plays = { "pitch_bend", "portamento", "mono", "sustain", "tuning" },
  controllers = { "pitch", "cutoff" },          -- what a wheel can move

  voice = { name_size = 16, params = {
    { "cutoff", "number", 1024, min = 0, max = 2047, label = "Cutoff", was = { "filter_freq" } },
    { group = "osc", count = 3, label = "Osc",          -- osc1.wave ... osc3.width
      { "wave", "choice", "pulse", choices = { "triangle", "saw", "pulse", "noise" } },
      { "width", "number", 2048, min = 0, max = 4095, since = 2 } },
  } },
  banks = { { name = "Factory", voices = { { name = "Lead", ["osc1.width"] = 1000 } } } },

  tg = { { "chip", "choice", "6581", choices = { "6581", "8580" }, menu = "tone" } },
  modulation = { { "cutoff", min = -2047, max = 2047 } },   -- moved at audio rate
  settings = { { "sid.clock", "choice", "pal", choices = { "pal", "ntsc" } } },
  cc = { [74] = "voice.cutoff" },

  code = "sidvoice",                            -- optional: a private module, below
}
```

**From this the host makes everything by itself:** the voice's functions, files, JSON, undo,
Randomize, menus, targets, MIDI learn, the editor's schema. **The build makes the C++ side:** the
rows of `tgparam.h`, the numbers and ranges of the voice's parameters, the curve targets. The
core's C++ has two generic members in place of natives: `SetVoiceParam (n, value)` and
`GetVoiceParam (n)`.

**`code` is for what is not data.** It names a private module whose table replaces the parts it
has, each on its own: `voice` (load, copy, save in its own form), `banks` (files on the card),
`sysex`, `format` (how a value shows, if it depends on another), `migrate`. `square` needs none; the DX7
needs them all. What it may use of the host is one table given to it, not the host's modules.

## How upgrades stay painless

1. **Add, never change.** A new field is optional and has a default. A host that does not know a
   field ignores it, and the build says so.
2. **Ask by name, not by number.** `needs` names a thing the host can do; one it has not stops the
   build with a sentence. `api` goes up only when a field changes its meaning.
3. **An old `api` is brought up in one place:** `Upgrade[n]` makes interface n into n + 1 before
   anything else sees it. The rest of the host knows only the newest.
4. **The C++ base class has a default for every optional member** (found when it is compiled: no
   virtual call). A new call in the host does not break an old core.
5. **A path is for ever.** A renamed parameter keeps its old names in `was`; what no rename can do is
   `migrate[version]`.
6. **A performance says `core = { "sid", 3 }`.** What belongs to another core is kept as it is, and
   written back at a save.
7. **The build checks it:** `core.lua` against the interface, and what an older version saved
   (a file kept for each version) still read.

## What stays code

The sound; the DX7's 156-byte voices, SysEx, `.syx` banks, waves and algorithms. Its fields are
already tables (`voices.lua`), so `core.lua` can have them, but about 2,000 lines of private Lua
remain, and should: a format that described SysEx would be a language of its own.

**Not proposed:** two cores in one kernel, a core's C++ loaded from the card, a language for
layouts. The patch editor's drawings stay JavaScript, chosen by a name in a group (`widget = "adsr"`).

## The trial

A throwaway copy (`~/build/core-proto`, `src/cores/proto`), with no change to the host:

- **The square core as data:** 25 lines (`spec.lua`) and a generic loader (`corespec.lua`, 182 lines), in
  place of its 178 lines of Lua. Built and started in QEMU, it passes all 8 checks of `tests/run-core.sh`: notes,
  menus, targets, curves, undo, files, JSON, a full reset.
- **The DX7's TG parameters:** all 14 rows of `coreparams.h` can be made from `TGRows`, with the
  same ranges and defaults.
- **A quad SID's description** (three oscillators as a group, choices, switches) loads: 27 parameters.
- **Versions apart** (on the host): a core of interface 1 on a loader of interface 2; a renamed
  parameter read from an old voice; an unknown field ignored and reported; a need not met refused.

Not tried: the DX7 as data; a group in the menus (finding 5 stops it); the build making C++ from the
file; the patch editor.

## The order of work

Each step leaves the DX7 with the same samples and the same expected outputs, and is a commit or two.

1. **The loader** (`corespec.lua`), its checks, and `square` as data. The generic voice members.
2. **Generated C++:** `coreparams.h`, the voice's parameters, the curve targets, with the base class's
   defaults. The DX7's 14 TG parameters come from its rows.
3. **Groups in the host:** no `op%d` left; the menus by place (`menu = "tone"`), not by the text shown.
4. **Performances** that name their core and keep another's settings.
5. **The DX7 as `core.lua` and `code`**; its settings moved out of the host's schema; private names.
6. **The editor's schema** from `core.lua`.
7. **A SID-like toy core** with three oscillators, written from the guide alone: the test that the
   format is enough, before a real one.

The hard ones are 3 and 5: they touch the menus and every DX7 path. 1, 2 and 4 are small and are
worth having whatever is decided about the rest.
