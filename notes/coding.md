# Coding standard

> **Read it** before writing code, Lua or C++, and follow it.
> **State:** the standard. Old code follows as it is touched. Defaults, not laws: break one when the reason is better than the rule, and say why in a comment.
> **In short:** Lua: two spaces, the API at the top of the module, `nil, why` for a failure, no globals, all that runs by itself through `fault.call`, no garbage for each note. C++: Circle's style;
> a native checks all that Lua gives it, and counts from 1. Tables, not if-chains; a default is written once; what a release's files may have never changes.

The conventions that scripts see (numbering, units, names of settable things) are in [`design.md`](design.md#conventions-scripts-side), Conventions.

## Lua (`src/lua/`, `examples/scripts/`, the data files)

### Layout

- **Indentation: two spaces**, no tabs. People open these files in any editor —
  Notepad, a phone's FTP app, a web form — and tabs show at 8 columns or get
  mixed with spaces there. The same goes for every Lua file Lua writes out
  (performances, settings, MIDI learn).
- A module begins with `-- name.lua: what it is, in one line.`, then the
  **API block**: each public function or field, its arguments and what it
  returns, as
  ```lua
  --   sched.after(ms, fn, ...)   run fn(...) once, ms milliseconds from now
  ```
  then whatever a user of the module needs to know (when things run, who owns
  what, what fails how). The block is the module's documentation: keep it true.
- Then the `require`s, then `local M = {}`, the code, and `return M`.
- **Requires at the top**, each module under its own name (`local fx =
  require "fx"`; a field may be taken there too, `local log =
  require("util").logger("fx")`), not `require("fx").find(...)` further
  down. A `require`
  inside a function only where the top cannot have it, and the module says
  which and why once, after its requires (`-- Fx is required where used: it
  requires this module.`). The reasons:
  - a cycle: the other module requires this one, directly or not;
  - the boot does not load it (`patch`, `perfjson`, `tx81z`, `demo`), so
    the boot stays quick;
  - the host tools load this module, where there is no `native` or `synth`
    (`perffile`, `patch`, `voices`, `waves`, `config` and the data
    modules).

  Never one on the per-note path.
- Lines up to about 100 columns.

### Names

- `snake_case` for functions, fields and locals.
- **`UpperCamel` fields of `M` are constants a user may change** (`M.SlowMs`,
  `voices.PerBank`, `pckeyboard.Velocity`), through the `modules` setting or a
  script. The module never writes them itself, and reads them when it uses them
  (not into a local at load: then the change would do nothing). Tables meant to
  be extended (`M.Shapes`, `M.Services`) are `UpperCamel` too.
- `lowercase` fields are live state, or mirrors of a setting (`M.sync_beats`
  set by `configure`): a script reads them, the module writes them.
- Getters and setters: `x()` reads, `set_x(v)` writes (`synth.master_volume()`,
  `synth.set_master_volume(v)`). `get(tg, path)` / `set(tg, path, v)` where the
  thing is chosen by a path or name.
- `local native = require "native"` (not `N`). On a hot path, cache the
  functions it uses as locals: `local md_tg_keydown = native.md_tg_keydown`.
- No globals. A function that must come before its use is a forward-declared
  local.

### Errors and results

- A public function that does something returns its value, or `true`; or
  **`nil, why`**. `why` is a sentence for a person: `"TG17: not a TG"`,
  `"bank 3: no such bank"`. Never a bare `false` or `nil` with no reason.
- A question is answered `true` or `false`: a predicate (`util.same`,
  `sched:cancel`'s "was it waiting"), and a handler's "handled" (a MIDI or
  OSC handler, `ui.midi_button`): `false` there is an answer, not a failure.
- Work done later (a performance job) that fails says why where the user
  sees it (`fault.warn`), since no caller is left to tell.
- Clamp numbers that are out of range (and say so if it matters); refuse things
  of the wrong kind.
- Bytes from outside (a packet, a file, SysEx) are never read as a `float` or `double` through the FFI unless
  a NaN among them is caught first: LuaJIT keeps a NaN's payload, and with GC64 its bits are a pointer to it.
  The next look crashes the kernel (`osc.lua`'s readers: they give `0 / 0` for one).
- `error` and `assert` only for mistakes in calling code (a callback that is not
  a function), never for data from a file, a setting, MIDI or a script's values.
- Code that runs on its own — a hook, a task, a tick part, a console command,
  a watcher, a module's release — runs through `fault.call` (or the hook and
  scheduler runners, which do the same and also check for slowness). Plain
  `pcall` only where the failure is expected and handled on the spot (parsing
  a user's file, Lua typed at the console, a module name from the settings),
  or to restore state and re-raise. Never a `pcall` whose error goes nowhere.
- A task of MiniDexed's own is made with `local sched = require("sched").own`: it goes on through a System
  Reset, which cancels the others.
- Something a script registers that fails is removed, and its script told
  (`hooks.failed`), whatever kind of thing it is.

### Logging

- `local log = util.logger("module")` at the top. `log(fmt, ...)` is a notice
  (what happened), `log.warn(...)` something degraded, `log.error(...)` a
  failure. Failures must be at error level: with `debug.log = "error"` they are
  all that is shown.
- **`fault.warn(where, text)` for a problem the user should see** without a
  serial console (it goes to the menu's Problems): a bad setting, a performance
  value out of range, a file that cannot be read. Warn once, not every time the
  same thing is looked at.
- Messages: `"module: what, in lower case"`, no full stop. Name the setting or
  file to look at: `"net: off (network.enabled)"`.
- No bare `print` in the modules; examples may print.

### Settings

- A module that has settings has `M.configure(cfg)` that reads **its own
  section** from the `cfg` it is given, and registers it:
  `config.on_change({ "section.a", "section.b" }, M.configure)`. `M.start(cfg)`
  is its boot step if it needs one. Applying a setting must also undo it: a
  setting taken away goes back to the default in the engine too.
- A default lives only in [`configschema.lua`](../src/lua/configschema.lua) (settings) or [`perffile.lua`](../src/lua/perffile.lua) (TG
  fields). Code does not repeat it: read `config.default(path)` or the schema
  row's range when it needs one.
- **What a release's performances may have stays:** a TG setting's, effect parameter's or voice
  field's name, kind and default, and all of its range and choices. A save leaves out what is at its
  default, so another default changes what people saved. New things are free, and so is a
  wider range. Not sure yet? `draft = true` in its row. [`tools/released.lua`](../tools/released.lua) compares with the
  record of the releases (host test `released`), and says how to break the rule on purpose. Why, and what a
  file holds: [`compatibility.md`](compatibility.md).

### Things scripts add

- Each belongs to its owner, `hooks.owner_now()` when it is made, and goes on
  `hooks.on_release`. A replaced thing (a console command, an action, a named
  response, a setting) is a chain — each entry's `.replaced` is the one before — and
  release takes the owner's entries out with `util.unstack`, so unloading in
  any order brings back what is left.
- Notifications scripts may want are hook points, not a single callback field.

### Data over logic

- Lists and tables a user can read and change, instead of if-chains: boot steps,
  tick parts, menus, services, SysEx messages, schema rows, shapes.
- Ranges, sizes and counts come from the table or the native that defines them
  (`voices.VoiceSize`, `native.md_tg_max()`), not literals (`156`, `16`).

### The hot paths

- MIDI note handling, `main.tick` and anything that runs every pass make **no
  garbage**: no tables, closures, strings or `ffi.new` per message. Buffers are
  made once. `config.get` cuts its path up at each call: keep what it gave, till `config.on_change`.
- Natives used per note are cached as locals.
- Slow work (files, listings, parses) runs in steps through the performance
  jobs or `sched`, so the queue drains between them.

### Helpers

- Use `util` rather than another copy: `util.clamp`, `util.round`, `util.copy`,
  `util.same`, `util.lookup`/`util.put`, `util.hex`, `util.logger`,
  `util.unstack`. When a third module needs a helper, it goes into `util`.
- Files through `datafile.read`/`write` (a power cut leaves the old file or the
  new, whole);
  what is written as somebody plays through `jobs.write_file`, and a job's other files within
  `files.beside` (a task's work: the card pauses for seconds).

### Comments

- Plain English, British spelling ("centre", "behaviour"), for someone who knows
  Lua but not this code. Say why, and what is not obvious; not what the next line
  plainly does.
- A side note in brackets: `-- (C++ counts from 0)`.
- Keep comments true: a comment naming a function or class that has gone is a
  bug.

### Examples (`examples/scripts/`)

- They are what users copy: the best use of the API, no `native`, no byte
  offsets (voice fields by name: `patch`, `synth`), settings lines that are
  valid as written. Each returns `{ unload = fn }` if it leaves anything behind,
  and keeps its saved data in one table under its own name in the performance.
- [`tests/lua/examples.lua`](../tests/lua/examples.lua) loads them all.

## C++ (`src/`)

C++ keeps Circle's style, since it sits beside Circle and Synth_Dexed and shares
patches with them. Files taken whole from elsewhere (the plate reverb,
[`circle_stdlib_app.h`](../src/core/circle_stdlib_app.h), mt32-pi's network code) keep their own style; a
change to one follows the code around it.

### Layout and names

- Tabs, Allman braces, a space before a call's parentheses: `Foo (x)`.
- Classes `CName`, types `TName`, members `m_` with Circle's prefixes (`n`
  number, `b` bool, `f` float, `p` pointer, `uch` byte), file statics `s_`.
- Header guards `#ifndef _name_h`. Include the file's own header first, then
  the project's, then Circle's, then the C library's; include what you use.
- Constants `static const` or `constexpr`; `#define` only for preprocessor
  switches.
- `bool`, `true`, `false`, except where a Circle signature needs `boolean`.
  `uint8_t` and friends for sized values; `unsigned` for counts and indexes.
- Each file begins with its name, what it is, and its licence and origin.

### The natives (`lua_support/`)

- `md_<area>_<what>`; anything taking a TG is `md_tg_...`. A pair that reads
  and writes the same thing is `..._get` and `..._set` (`md_tg_op_tables_get`).
- What a user counts, counts from 1, as Lua does: TGs, operators, voices,
  curve and table slots, thru routes, encoder slots. A native converts at its
  top and checks the range in one place (`ToIndex`); 0 is "none" where one is
  needed (`md_tg_op_table_get (tg, op)`: the sine). Ids Lua only gets from
  an info native and hands back (effects, their parameters, buses, controls,
  curve targets, devices) are C++'s own numbers.
- **A native checks everything that comes from Lua**: ranges, and pointers for
  `NULL` (a Lua `nil` arrives as `NULL`; a data abort halts the Pi). Never an
  `assert` for that.
- Success is `1`/`0`; counts and handles are `>= 0` with `-1` for none;
  error codes are negative, from one documented list per area (I2C's,
  FatFs's `FRESULT` negated for the files).

### Concurrency

- **What two contexts touch has a mark** where it is declared (contexts: an interrupt, a Circle task, the main loop, the audio cores), and so
  has the function that does work in steps which a cut, an error or a retry can end in between. In Lua too, after `--`:
  ```cpp
  // SHARED: core 0 sets, core 1 reads; guard: lock m_SpinLock
  // STEPS: 1 data, 2 its name; cut after 1: nothing is seen of it; retry: from 1
  ```
  The guards are few: `lock NAME`, `flag NAME`, `atomic`, `irq off`, `volume lock`, `no yield`, `one context: WHICH` ([`tools/shared.py`](../tools/shared.py)
  says what each promises). It lists the marks, `--changed` those that a change touches: read these, both sides of each. The host
  test `marks` finds a `volatile`, a lock or an atomic without one. Nothing else has a mark.
- **The few places where a mistake stops, hangs or silences the Pi, spoils the card or loses somebody's work** have a mark of their own above the
  function, in C++, Lua and `deploy.py`:
  ```cpp
  // CRITICAL (transaction): a file lost, both the old one and the new; held by: f_replace, one step on the card
  ```
  `tools/shared.py --critical` prints the map, by kind (`race`, `transaction`, `stall`, `hardware`): under 2 % of the code. A change there is read twice,
  every caller too, and gets a test that fails without it. At most 70 may have one, so a new one is weighed against the least of them; better is to
  send the risk through a place that is there (a file through `placefile.h` or `datafile.lua`, a pin through `CGPIO::IsPin`). In Circle, whose sources
  have no marks of ours, these are: `ff.c` `f_replace`; `emmc.cpp` `EnsureDataMode` and `DoDataCommand`; `mmchost.cpp` `RequestSync`; the waits of
  `i2cmaster.cpp`; the cancelled transfers of `xhciendpoint.cpp`, `xhcicommandmanager.cpp` and `dwhcidevice.cpp`; `usbmassdevice.cpp` `SetGone`.
- A spin lock is held for a copy, never for DSP or for clearing buffers. (The one exception is a TG's,
  held for its whole render, on purpose: [`tgevents.h`](../src/audio/tgevents.h).)
  Changes for the audio core go into a mailbox under the lock; the audio
  core takes them at the start of a buffer and applies them itself
  (`CEffects`). What the audio core owns, only it changes.
- One word that two cores share, with nothing to guard it, is a `CShared` ([`shared.h`](../src/audio/shared.h)). **Two that belong
  together** (a fade's target and its step) are set and taken under a lock: read one by one, they are now and then of two changes.
- Status flags between cores are `volatile`, with `DataMemBarrier ()` on both sides: what the flag tells of, the barrier, the
  flag; and the flag, **the barrier**, what it tells of. Only the flag is `volatile`: a missing barrier then fails the host test
  [`races`](../tests/host/races/), which runs the engine with a thread for each core. State that is new and shared goes into that test.
- **Whatever waits lets others run:** each FatFs call, a USB or network transfer, `Yield`. What was looked at before it is looked at
  again after it (a cache's entry, which file, which card).
- What is written in two steps is put back if the second fails, and an error is not "there is none" (`FR_DISK_ERR` is not
  `FR_NO_FILE`). [`saves`](../tests/host/saves/) and `takes` fail the card at each step in turn: a new kind of file is a few lines there.
- No `new`, no logging and no `std::string` work in an IRQ or on the audio
  path ([`tools/audiopath.py`](../tools/audiopath.py) follows the audio's calls in the built kernel and says if there is one); no variable-length arrays on the audio path (fixed `MaxChunkSize`
  buffers).

### Errors and logging

- `assert` only for the code's own invariants, never for input from Lua, MIDI,
  the network or a file.
- `LOGERR` something failed here; `LOGWARN` degraded; `LOGNOTE` state;
  `LOGDBG` development. Input from outside (a bad packet) is not an error of
  ours: debug level, or counted.
- C++ decides no policy a user would want to change: that is Lua's, and C++
  takes it through a native's arguments, not by reading a setting itself.
