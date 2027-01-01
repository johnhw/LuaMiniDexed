# How this MiniDexed is built

> **Read it** before you move anything between C++ and Lua, or change the main loop, resets, faults, the boot, the card, scripts, settings or performance files: the part on your subject, and [Decisions taken](#decisions-taken).
> **State:** as built. [`architecture.md`](architecture.md) has it drawn.
> **In short:** Lua decides everything that a user might change; C++ has what runs at audio rate or in an interrupt, the drivers, and what must work with Lua stuck. One main loop on core 0 does all in short steps, as notes wait for it.
> Every piece of Lua runs guarded, and each failure has a smaller way back than a restart: drop the script, reset Lua, safe mode, a safe boot.

**Parts:** [Goals](#goals), [The split](#the-split), [The main loop and latency](#the-main-loop-and-latency), [Robustness](#robustness),
[The card in RAM](#the-card-in-ram), [Bad wiring](#bad-wiring), [Scripts and hooks](#scripts-and-hooks), [Sequences](#sequences), [Settings and performances](#settings-and-performances),
[Conventions (scripts' side)](#conventions-scripts-side), [Decisions taken](#decisions-taken).

The larger parts have notes of their own: [`synth.md`](synth.md), [`waves.md`](waves.md), [`core-design.md`](core-design.md), [`hdmi.md`](hdmi.md), [`recording.md`](recording.md), [`memory.md`](memory.md),
[`remote.md`](remote.md), [`patch_editor.md`](patch_editor.md). The user's side is in [`docs/`](../docs/).

## Goals

Small, simple, fast and configurable, and Lua first ([`philosophy.md`](philosophy.md)). As a performance instrument: a Lua failure never crashes, hangs or silences it for long;
a MIDI panic always works; a full reset over MIDI or from a button restores a known good state. No fixed parameter where a setting will do, at start-up and at runtime.

## The split

### C++ (`src/`)

[`src/README.md`](../src/README.md) has the folders, and each folder's README its files. The changes to other people's code are diffs, put on at build time: [`upstream_patches.md`](upstream_patches.md).

What stays in C++ and why (the rule: only what is better in an interrupt handler,
or for speed or concurrency, **and** has nothing a user would configure):

- Audio: the TGs, mixing, effects, curves (advanced per audio buffer on the audio core),
  click-free ramps for pan, sends and volumes, performance-change fades, mute.
- MIDI byte parsing (`CMIDIParser`, MIDI 1.0 exactly) for serial, UDP and USB SysEx
  joining; MIDI thru (latency).
- The panics (All Sound Off, Reset All Controllers, All Notes Off, System Reset), taken
  as they arrive so they work while Lua is busy or stuck. Lua gets them afterwards too.
- The reset SysEx (`F0 7D 4D 44 05 flags F7`), the reset button, the Lua watchdog, the
  MIDI and fault LEDs.
- Drivers and the network stack (Circle).

The whole of the C++ outside the sound was read against this rule on 24 December 2026. Looked at and left, so as not to ask again without a new reason:

- **Finding modules on the card** (`luaengine`: the index, a copy's last line): it is
  what loads Lua, safe mode included.
- **The HDMI log panes' wrapping and history:** they show the log before Lua runs and in a
  panic. **The fault LED** (the Pi's red one too) and the reset button's settings: they work with Lua stopped.
- **FTP, telnet, RTP-MIDI:** tasks with waiting sockets of their own, which Lua has not.
- **What a device holds** (notes, pedals, let go when it is unplugged, or its active sensing
  stops): the messages go the way of its own, thru routes included.
- **The WAV header, the engine's dumps for tests, `luatest`:** nothing gained.

### Lua (`src/lua/`)

Built into the kernel (compressed, with each module's bytecode, loaded on `require`).
The card has no copies of them; one put in `SD:/lua/` is found first, so a user edits a
module without a rebuild, and a card module that fails to load falls back to the built-in
one. A copy says itself, by its last line with the hash of the rest, whether it was edited: only then is it
used, so an update of the kernel never leaves an old build's code running ([`build.md`](build.md#refreshing-a-pi-during-development), Refreshing a Pi).

[`src/lua/README.md`](../src/lua/README.md) lists every module and what it does.

### The natives

C++ hands Lua function pointers (`CLuaAPI::Register`, [`lua/native.lua`](../src/lua/native.lua)), called through
the FFI; there is no `dlopen`. They are small and generic: a TG parameter by number
(`md_tg_param`, with its range table `md_tg_param_info`), a voice's bytes, an effect
parameter, a curve slot, a GPIO pin, a file. Policy (what a CC does, what a menu shows,
what a file means) is Lua's.

## The main loop and latency

- One main loop on core 0. MIDI interrupts queue events; `main.tick()` drains the queue
  and runs its parts in turn (events, scheduled tasks, performance jobs, UI, menus,
  display, network, console). There is no C++ note fast path (decision below): note
  latency is how long a pass takes (measured: [`performance.md`](performance.md)).
- Slow work runs in steps that let the queue drain: performance load and save, listing
  banks, display writes (only changed characters, a few bytes a pass), SD writes in
  32 KB blocks, I2C transfers with a time limit.
- **What a job wants of the card is done by a task** on core 0 ([`files.lua`](../src/lua/files.lua), [`fileapi.cpp`](../src/lua_support/fileapi.cpp)), and the job yields until it is done: a card pauses for up to seconds
  in a write. One piece of work at a time, a whole file: the text is copied, so nothing of Lua's is pointed to; it goes to `NAME.md-tmp` and then takes the old one's place; the job says that it is saved when the task has.
  A restart of Lua first ends the one under way. A restart of the Pi waits for the jobs, as before. The boot guard's record goes the same way.
- Lua's garbage is collected a little in each pass ([`collector.lua`](../src/lua/collector.lua)), not by whoever asks for memory at the wrong moment.
- `lua.late_note` (100 ms): note ons that waited longer than that (Lua held up) are
  skipped; their note offs and everything else play.
- The audio runs on its own core(s); Lua and the audio core share curves, ramps and
  effect parameters through small locked copies.

## Robustness

### When Lua fails

- Every tick part, boot step, event, hook, scheduled task and console command runs
  through `fault.call`: an error is logged in full once, repeats are counted, and Lua
  goes on. A script's hook that fails, or is too slow time after time, is removed; one of a
  MIDI message takes the script's other MIDI hooks with it, so no note is left half changed. A hook
  that leaves malformed MIDI is undone.
- The watchdog (a 10 ms timer) interrupts Lua code that runs too long
  (`lua.watchdog_stop`, 1 s) with an error; it can reboot if Lua stays stuck. User code
  runs in the interpreter so that it can be interrupted: the scripts, the console's lines,
  and the modules they require that are not MiniDexed's own.
- One pass of Lua that runs over 10 s, whatever it catches and however often it reads the
  card, is ended (the hard stop: from then on every instruction is an error), and the
  script that was running is unloaded (`main.interrupted`).
- If `main.tick()` itself fails: a full reset; again before it has run 60 s, a reset in safe
  mode (built-in modules only, no scripts); again, Lua stays stopped, and the Pi restarts
  10 s later unless the reset SysEx or button tries again first. That boot counts as one that
  failed, so a cause that stays ends in a safe boot. There is no C++ fallback that plays
  notes (decision 6).
- A full reset closes the Lua state and boots it again as at power on (0.3 s on a Pi 4);
  the network and the console carry over. The engine keeps its state through it, so
  `synth.boot` puts every TG setting back at its default before the start-up performance
  (which may not load).

### Memory, files, and what comes at its time

- **Memory is in two parts** ([`memory.md`](memory.md)): large blocks (recordings, samples) have one of their own, and cannot take
  from the rest. Lua's is capped below C++'s heap; a script that runs out is refused, its garbage is freed, and the
  synth goes on.
- A file saved or uploaded takes the old one's place in one step (`f_replace`,
  [`upstream_patches.md`](upstream_patches.md)): a power cut leaves the old one or the new. A reboot asked for waits
  for the FTP server's write in progress.
- The settings file that last ran is kept (`minidexed.last-good.lua`) and used if a new
  one cannot run. It is kept after 10 minutes, or a minute if there is none yet: settings whose fault
  comes later must not take the place of those that worked, which level 1 of a safe boot uses. Not after a full reset, as C++ still
  has the settings of the power on: the new file has only half run. The hardware watchdog (15 s) restarts a Pi that hangs outside Lua.
- **What comes at a time, whatever else goes on, is a row of one table** (`CKernel::TDeadline`): the restart 10 s after Lua stopped for good, the
  audio that wrote no chunk for 3 s, a reboot that was asked for and that Lua forgot, the end of a boot that was asked for with minutes. The main loop looks at each in every pass.
  Audio that stopped restarts the Pi at once, with that as the reason; the hardware watchdog, which gets no kick any more, is behind it.
- **A reboot asked for waits for a save** (`card.reboot`): a recording is only in memory until it is on the
  card. Five minutes at most, and asked again it comes at once. The guard's own restarts, `md_tryboot` and a Lua that is stuck
  do not wait.

### The sound when something fails

- What fails is quiet. A panic or a halt silences every sound output before anything else,
  and so does core 1 when core 0 hangs with its interrupts off (the DMA would play the last
  5 ms round and round: [`circle-sound-unstuck.diff`](../src/patches/circle-sound-unstuck.diff)). A reboot on purpose fades the output
  out. A TG whose sound is no longer a number starts from silence alone
  (`CSynthEngine::FinishTGs`), as an effect does; it is a problem the user sees. One over +40 dB is held to that: a number, but
  the delay and the reverb would have it for minutes.
- **A MIDI panic, however it is asked for, ends what makes notes too:** the `midi.panic` hooks run (an arpeggio, a
  file being played), and the matrix's controllers rest. The panic action, All Sound Off and System Reset also clear
  the effects' tails (a delay with much feedback rang for half a minute); All Notes Off lets them ring, as it lets
  the notes' releases.

### After a crash: the black box, the boot guard, safe boots

- **What came before a crash is kept** ([`support/blackbox.h`](../src/support/blackbox.h), [`blackbox.lua`](../src/lua/blackbox.lua)): events (a time, a kind,
  two numbers) and the end of the log, in the RAM page of `boot.mode` (below), each written out of the caches as it comes, since nobody
  says that a hang is coming. The next boot puts them on the card. A power cut loses them; a second card write for each event would cost more
  than it is worth.
  - **An audio core may add an event:** no text, no memory, no lock, as each of the two rings has one writer. So late sound has a time now, beside
    what else happened then. It could only be counted before.
  - **A power dip is told from a hang** by the RAM itself: a watchdog's reset leaves every bit as it was (0 of 260,000 changed, on a Pi 4), a moment without power does not (1 in 100, after a restart in an endurance run on a
    supply that the Pi called too weak). So some words of the box are a fixed pattern, and `CBlackBox::Damaged` counts what has changed. It is no hang to the boot guard's count either.
  - **Repeats are counted, not kept,** or a fault in every chunk would push out what led to it. Notes are not events.
- The boot-loop guard ([`support/bootguard.h`](../src/support/bootguard.h)): a halt restarts the Pi after 2 s, its message
  kept in the boot record on the card. The next boot finds how the last one ended, once, as one word (`TBootEnd`,
  [`support/keptram.h`](../src/support/keptram.h)), and counts it by a table: crashes, and cuts, two of which make as much as a crash.
  After 2 crashes, early or late, the next is a safe one ([`config.lua`](../src/lua/config.lua)): level 1, the last good settings; after 3
  level 2, those with the network and the HDMI screen off; after 4 level 3, every setting's
  default. Ten minutes of running clear it all.
  - **A cut** is a boot whose power went in its first minute, a reboot on
    purpose within 10 s of the boot (a script that reboots as it loads), and a reset with no word in the first ten minutes.
    A boot switched off or rebooted after its minute takes the cuts off, and the next is a normal one, but the crashes stay counted.
    All crashes are one count, early or late: a fault that comes now early, now late would not be seen for long with two.
  - **A hang leaves a mark** 1.5 s before the hardware watchdog ends the boot (`CBootGuard::Look`): core 0's timer interrupt
    makes it, or core 1 if core 0's interrupts are off. So it counts as a halt does, after the first minute too, and
    a switch-off never does. What nothing could mark (every core stuck, a button on the RUN pin, a cut of the power too short
    to clear the RAM) cannot be told apart, so each is a cut and no crash. As a crash it would make safe boots for
    someone with such a button; as nothing it would leave a loop that nobody ends.
  - **Power cuts alone stop at level 1,** where a cut can be told from a hang (the RAM page of
    `boot.mode`, below, on a Pi seen to keep it). A settings file, startup.lua, script or module changed since the last boot
    starts the count again: someone trying out settings must not lose the screen and USB, nor find that a script edited
    20 s a go is not run any more.
  - **From level 2 on nobody can reach the Pi,** so one that nobody uses for 10 minutes restarts normally
    (`main.leave_safe_boot`), unless the reset button asked for level 2. Once played or touched it
    stays: a break between two sets is no time to go back to the fault.
  - **The button's pin** is the settings file's in a safe boot too, and is not kept if it is low
    once the boot is stable (shorted).
  - **Where the card is locked** the count is RAM's only, and one an earlier boot left on the card
    is cleared as it is locked.
- A WLAN device that did not start is left as it is, and not started again until a reboot:
  Circle's driver halts if it is deleted then, or started twice.

### The boot's modes

- The boot's mode (`boot.mode`, [`support/bootmode.h`](../src/support/bootmode.h)): in every mode but `normal` nothing
  writes to the card. It is locked in Circle's card driver from the first line of `main()`,
  and opened once the settings say `normal`, so what must write early (the boot record)
  waits for that. [`card.lua`](../src/lua/card.lua) says why in words, for every file opened,
  made or removed through Lua.
  - **The way back is a request kept in RAM:** one page below Circle's coherent region ([`support/keptram.h`](../src/support/keptram.h)), which
    nothing else uses, written out of the caches. A reset leaves RAM as it is; a power cut
    does not. It holds the next boot's mode, taken as that boot starts, the black box, and the boot record,
    so that crashes are counted while the card is locked. Nothing on the chip is made for this:
    the reset status register (`PM_RSTS`) has bits the firmware reads as the boot
    partition, and the firmware's tryboot flag needs a second `config.txt`.
  - **Nobody is locked out by a Pi that loses its RAM in a reset:** a card is locked only once
    this Pi, by its serial number in the boot record, was seen to keep it. If that is not
    known the first locked boot reboots once to find out (once more if nothing came through: the
    power may have gone just then), and leaves the card open if nothing did again. The Pi 4 keeps it; QEMU does too.
  - A safe boot takes the mode from the settings file itself, not from the last good
    settings or the defaults it uses: a crash must not open the card.
  - **What a mode is without is data:** [`bootmodes.lua`](../src/lua/bootmodes.lua) lists the capabilities, and each mode's; a setting that needs one
    says so in its own row ([`configschema.lua`](../src/lua/configschema.lua): `needs`, `without`). No code asks which mode it is, only for a capability (`config.has("scripts")`, C++'s
    `GetBootScripts`). The lockdowns name what they have, so that a capability added later is off there until someone decides otherwise.
  - **Held, not set:** a mode's settings are put in after the file, the board and `engine.preset`, so none of those gets round it. The safe boots'
    (`safe` in the row) go the same way. `config.set` refuses them while the mode runs, but for a safe boot's: its network may be wanted, to mend it.
    A board's file has no say in `boot.mode`: it is read after the mode is worked out, and would stand over a request to open the card.
  - **C++ keeps out what Lua would only ignore:** SysEx is dropped before the queue and thru, and of a USB device only MIDI and hubs get a driver. A known
    device may come back after `boot.usb_settle` (a loose cable must not cost the keyboard).
  - **Without scripts the card's Lua modules are not used either.** The settings are read by Lua, so a module of the card's may have run by then:
    then the settings are read again with the built-in ones.
  - **One SysEx message is taken in every mode,** the reboot into a mode (7 bytes, exact). With MIDI on the serial port there is no console on it, and the
    lockdowns have no network: without this message, a Pi in a rack could be opened only by hand. The other way out of all of them is the reset button at power
    on. That pin is read before the settings, from the boot record, so it is written there as the card is locked.
  - **A mode can be asked for with minutes** (`reboot lockdown 5`): C++ reboots when they are over, from the main loop, with no help from Lua, the network or a
    person. If the loop hangs, the hardware watchdog does, and the request is gone by then. It is how a lockdown is tried on a Pi nobody can power-cycle.

## The card in RAM

`boot.sdram` ([`support/ramcard.h`](../src/support/ramcard.h), [`sdram.lua`](../src/lua/sdram.lua)): the card's files are read into RAM, and then no command goes to the card.
`iron` and the lockdowns always have it.

- **Sectors, not files.** All that touches the card goes through [`diskio.cpp`](../src/support/diskio.cpp): FatFs, C's stdio, Lua, FTP, the recorder's own writer. A map of its sectors there
  changes nothing above it. A file system in RAM would have been a second volume, with every path, the copying and what FatFs is asked for done twice.
- **Lua chooses, C++ reads.** Lua walks the folders and names the files, by a table of what to leave out. C++ follows each one's clusters in the FAT, which it has by then. So a build or a
  setting can leave out other things, and the steps are main-loop steps like any other.
- **While it plays, after the start.** The boot is as quick as before. Until all is read the card is used as if there were no such setting, and what is written to it is
  kept here too. So giving up (it does not fit, the card fails) is only to forget what was read. It begins after the start's own writes (a crash's log, uploads put right), so these are on the card.
- **What is not here is an error, never something else:** a sector of a cluster that was in use on the card and was not read cannot be read. One of a cluster that was free reads as zeros (it
  would have been anything). `lfs.lua` and FTP say it in words.
- **It does not fit: the card stays in use, in every mode.** For iron the largest files could have been left out instead. But a font missing on stage is a TG that is silent, and a card in
  use is only what iron was until now.
- **The capability is `sdcard`, not `sdram`:** the table in [`bootmodes.lua`](../src/lua/bootmodes.lua) says what a mode is *without*, and what iron is without is the card. So it
  holds the setting at true by the same rule that holds others at false.
- **A sync is one step.** The user's words allow lost data, but not a damaged card. FAT has no order of writing that is right for any set of changes (a cluster
  freed and used again, a file renamed over another, a name across two sectors). So: what goes to clusters that are free on the card is written where it belongs, as no one sees it before the FAT
  names it; the rest (the FAT, folders, files changed in place) goes to a free place first, and one sector, `SD:/data/sync.dat`, says where. Then it is written where it belongs. The next
  start finishes it if that was cut, before any file is read, in every mode: the card is not left half written because `iron` was asked for.
  The host test cuts it, and the start after it, after every sector.
- **A sync that cannot be finished** (the card fails again, or the journal is damaged) leaves the journal where it is, and the card locked for that boot, whatever its mode: `readonly`, and Problems says why. Used as ever, what
  was saved then would be written over by the old journal at the next start that can read it. A sync that failed while MiniDexed runs is taken up again only on the card that has its journal: another may have been put in.
- **The same card.** Before a byte is written the FAT and the folders as loaded (or as last synced) are compared with the card's, by hashes. If anything else wrote to it, the sync is refused.
  It is a help, not a proof: a file changed in place, with its size, date and clusters as they were, is not seen. To compare all of the card would take as long as to load it.
- **The boot guard** cannot tell a card that is let go that a boot went well. So with `boot.sdram` it does as on a locked card: the card's record is cleared as the boot begins, and RAM's counts
  ([`bootmode.cpp`](../src/support/bootmode.cpp), `Settle`). A Pi whose RAM does not live through a reset would then not count its crashes; none is known. In a safe boot the card is
  used, in every mode: loading it may be what failed.
- **The driver goes on as it is,** only unasked: the card's clock and power stay on. A sync starts with a read, twice if need be, as a card that was out fails once.
- **What it costs without the setting:** a test of the state for each transfer, and at power on one look for `sync.dat`, in the folder where the boot guard looks next.

## Bad wiring

**Auxiliary LED displays** (`display.segments`) reserve I2C even without a DAC or main
display. Pinguard recovers the bus. Pinsafe checks each configured address separately.
An address alone cannot identify an HT16K33. The walkthrough asks before sending any
commands to a candidate. These displays follow the menus through Lua records, so a
script can replace their view without changing the main display. [Guide](../docs/segments.md).

A new user's hardware is wired by hand, and some of it wrongly. Two modules, apart on purpose:

- **[`pinguard`](../src/lua/pinguard.lua) protects, always, for everyone** (`controls.guard`). It does as little as it can: each check is for
  something that harms the Pi or the sound, and costs nothing while all is well. A shorted output is not driven, by anyone: C++ keeps
  which pins are (`md_gpio_shorted`), as a Lua reset forgets them and cannot try the pins again while their devices run; an I2C
  device cut off in a transfer is clocked free; a button that is down as it is set up, or chatters, does nothing
  ([`ui.lua`](../src/lua/ui.lua)); an encoder's pin with a signal on it is switched off in its interrupt handler
  ([`core/encoder.cpp`](../src/core/encoder.cpp)). That last one must be C++'s: GPIO interrupts come back as soon as they are served, so a few MHz
  on a pin leave core 0 no time for Lua, and the hardware watchdog would restart the Pi at every boot.
- **[`pinsafe`](../src/lua/pinsafe.lua) explains, with the demo** (`debug.pinsafe`). It may take a fifth of a second and use every pin nothing else has.

How it goes:

- **When.** The survey needs the pins before their devices do, so it runs from `config.load`, at power on only: the settings
  are known, and the display, the sound and serial MIDI are not started. The rest is a boot step, and a task that
  makes the findings again twice a second while its owner tries things.
- **Weak first.** Each pin is read pulled up, then pulled down, by 50 kOhm: that harms nothing, and tells open, held high and
  held low apart. A pin is driven only if the settings name it or nothing holds it, for 8 us, with interrupts off so that it stays so short:
  that tells a short from a resistor, and finds wires that touch.
- **Data in, data out.** The survey takes its pins as a table of functions, and the advice takes the survey: so
  every fault is tried on the host, on a made-up circuit of resistors ([`tests/host/pinsafe`](../tests/host/pinsafe/)), at any input threshold a Pi
  may have.
- **It says only what it knows.** A pin that nothing holds may have nothing on it, a knob at rest, or a DAC, which only listens.
  Those are "to try", never "wrong", and moving the knob settles it.
- **What it changes** (a display's address) lasts until the next start, and never goes into the settings file, a checkpoint or an
  undo (`config.set_for_now`): the report has the lines to copy. Someone who fixes the wire instead must not have to undo anything.
  A knob on other pins, or with a wire in another hole, it only tells of: whether two pins are swapped is a guess, and only the
  walkthrough asks before it believes one (decided 27 December 2026).
- **The walkthrough** (`debug.walkthrough`) comes after the survey and builds on it; `pinsafe` alone is as it was. Its rules, found by playing
  thousands of made-up users on the host, most of them confused (26 December 2026: what they broke is in the host test `pinsafe`):
  - **What can be seen is not asked.** An answer is needed only for what the Pi cannot sense: light, a readable display, sound.
  - **Any part that works can answer,** as the parts that would answer are the ones being tried.
  - **Nothing is changed on one sign.** A knob that counts backwards may only have been turned to the left: it is asked for again first.
  - **A press is not a turn.** A wire is astray only if its pin moves in turn with the one that is right (`watch.lua`'s `followed`):
    a loose wire and a few presses once looked like two wires swapped.
  - **Nothing takes effect half way.** What is switched off goes as it ends (an encoder taken out of the list would renumber the others); what is found
    is written only at a yes, whole, after it was run and checked, with the old file kept beside it.
  - **A small display may be all there is.** It says one thing that stands still, in at most 15 letters, and never a sentence in
    pieces: a person who has a knob in one hand cannot read one. The rest is in a guide beside them ([`docs/lcd_guide.md`](../docs/lcd_guide.md)),
    under the same words; the host test compares the two. A question has its answers under it all the time. The welcome lies over messages
    until a control is used, and the walkthrough takes the controls: so it ends the welcome itself.
  - **What did not help is put back:** a volume turned up and still not heard would be far too loud once the wire is mended.
  - **No way out loses anything:** a power cut, Esc and silence leave the settings file as it was, and the report says how far it came.
- **A network's name** goes into the report and onto the displays, not into the log, which may go to a syslog server or a bug report.
  The password is in none of them.

## Scripts and hooks

- Hook points cover every MIDI message by type, panics, UI events, menus, performance
  load and save, settings changes and the tick; scripts declare points of their own.
  A misspelt point is warned of. At the points that can be used up a handler's `true`
  ends the run; at those that only tell, it means nothing (`hooks.Points`).
- Everything a script registers (hooks, scheduled tasks, menu items, actions, console
  commands, routes, curves, settings handlers) has the script as owner and goes when it
  is unloaded; a setting it changed goes back to what it was, unless set since by someone
  else (`config.set`). System Reset puts the scripts back as at boot.
- A module of the user's own that a script requires is that script's: a copy for each
  script, released with it (27 December 2026). Loaded as nobody's, its handlers ran on after
  the script went, and after a System Reset, and one too slow was never removed. The
  cost: two scripts share its state only if `startup.lua` requires it first.
- Scripts are loaded from `SD:/lua/scripts/` at boot and over SysEx at runtime (off for the
  network by default). They run with full access to the Lua state, as the card already
  gives (decision 7).
- [`examples/scripts/`](../examples/scripts/) are tested by [`tests/lua/examples.lua`](../tests/lua/examples.lua).

## Sequences

[`sequence.lua`](../src/lua/sequence.lua) (30 December 2026) plays events at beats. Its head has the interface; here is why it is so.

- **Ahead by 30 ms.** A script's task on the beat (`tempo.at`) is as late as the main loop is. A sequence hands its notes to the
  engine up to `LookAhead` early with `midi.play`'s delay, which needs no C++. Measured in the host kernel (`test sequence`, by the
  frames at which the engine began the notes; 12 sixteenths at 150 bpm): with the loop held up 25 ms now and then, within 1.3 to 2.7 ms of each other
  from run to run, `tempo.at`'s 25 ms; not held up, 1.3 against 2.7 ms. What is left is the engine's: a delay is counted from
  the start of the next chunk, and rounded to a block of 64 frames. Not measured on a Pi.
- **Two readers.** What prepares a note (program, bank, volume, pan, sends, RPN) must come before it, and the engine
  has no delay for it: it goes with the look-ahead, up to 30 ms early. A pedal, a bend or a wheel that early would be heard under the notes before, so it goes
  when it is due. The second reader has these and the functions.
- **Beats, not times, in the store:** a tempo that changes moves only what is not handed over. The place is `tempo.beat()`
  less a start, never added up, so nothing drifts. `tempo.jumps` counts Start and Song Position: a jump is known, not guessed from the beat.
- **An end is not an event** but the length of its note, and what sounds is a list of the keys struck. So no edit, mute, transposition, loop
  or jump can part a note from its end. An end that comes while its note still waits in the engine is put after it there, so a stop inside the look-ahead leaves a very short note, not a held one.
- **Past the hooks.** The hooks have no delay, and a script that has been given a note 30 ms early would play it early. `to = "hooks"` is for
  who wants chords or transpose on it, and it is as exact as the main loop.
- **The store** is sorted lists of 4 beats each: adding to 20,000 notes takes about a microsecond on a computer. A pass with 8 sequences and 1280 events a second took
  13 µs on a computer (the engine's calls in it), and makes no garbage for an event.
- **smfplay is not built on it.** That plays a recording as it came in, with its devices and in ms; only its reader is shared.

## Settings and performances

- `SD:/minidexed.lua` holds the settings in sections; anything left out has its default.
  The schema ([`configschema.lua`](../src/lua/configschema.lua): path, kind, default, comment) is the one source: the
  defaults file [`src/config/minidexed.lua`](../src/config/minidexed.lua), the list in [`docs/settings.md`](../docs/settings.md), validation, the menus and [`tools/ini2lua.py`](../tools/ini2lua.py)
  (via JSON) all come from it. C++'s, the fallback when Lua fails, are made from it too
  ([`fromlua.h`](../src/core/fromlua.h), by [`tools/generate.lua`](../tools/generate.lua)).
- A value comes from a layer: the default, the board's file, `engine.preset`, the settings file, what `boot.mode`
  holds. The topmost that gives a valid one counts (`value_of` in [`config.lua`](../src/lua/config.lua)); no rule looks at what the value is. What is set over them while it
  plays is one list a setting (`over`): the menus', a CC's or the console's value, then one for each script, the last on top. But
  the files of releases up to lua-1.6 list every setting: with a board named, what in such a file is as it came is
  taken out first (`without_shipped`), since nobody can tell whether it was meant.
- Performances are Lua tables: `SD:/performance.lua` (the start-up one) and
  `SD:/performance/NNN_Bank/NNNNNN_Name.lua`. A TG or setting left out has its default.
  Scripts save their own data in a performance's `scripts` table
  (`performance.script_settings`, or the hooks). A save keeps what this Pi has no use for
  as the file had it: the TGs past its count, the data of scripts that aren't loaded, and
  what is not understood ([`kept.lua`](../src/lua/kept.lua)): a newer version's setting, choice or effect, a value
  past its range, a wave no script has defined, a voice or bank that cannot be used. It
  goes with its TG, or with its voice (undo, unison, checkpoints), and is written back
  until that very thing is set, or another voice loaded.
- What is asked of the performances is done in the order asked ([`jobs.lua`](../src/lua/jobs.lua)): Save, then a load, saves
  first. A newer load takes the place only of loads just before it, and a bank select only of
  one with nothing after it, so that nothing ends elsewhere than one by one (host test `perfs`
  tries every list of five).
- What an undo of a load goes back to is taken by the load's own job as it begins (its
  `before`), so that where the performance was, its sound, its scripts and their data and the TGs past the
  count are of one moment. A step is noted only then: a load that never ran, or failed, leaves none.
  A change made while a load is applied cannot be undone by itself.
- No save writes over a file that did not load, nor puts there what could not be loaded again (too
  large, too deep). Save as Default puts a `performance.lua` that did not load aside, as `.bad`.
- A script's data in the file stays until the script itself says otherwise: its save handler ran, and
  gave something else, or nothing.
- The data files run sandboxed, with an instruction limit.
- The old ini files are not read; [`tools/ini2lua.py`](../tools/ini2lua.py) converts a card, carrying the old
  loader's rules (its output is frozen, from when it was checked against that loader setting
  for setting: [`tests/host/ini2lua.sh`](../tests/host/ini2lua.sh)). Only files Circle or the firmware read stay:
  `config.txt`, `cmdline.txt`, `wpa_supplicant.conf`.

## Conventions (scripts' side)

(How the code itself is written: [`coding.md`](coding.md).)

- Numbers count from 1 in Lua: TGs, channels (1–16), voices, banks, performances,
  operators. The natives convert to the engine's indexes.
- One name and one unit for every settable thing: [`targets.lua`](../src/lua/targets.lua)'s names
  (`"tg3.cutoff"`, `"tg1.op2.level"`, `"sound.master_volume"`) in the units of the setting,
  used alike by CC maps, MIDI learn, actions, curves and modulation routes.
- Setters return `true`, or `nil` and why. Values out of range are held to the range.
- Times in milliseconds.
- Voice parameters in a voice table's numbers (algorithm 1–32, detune −7..7);
  `synth.voice_get`/`voice_set` are the byte layer.

## Decisions taken

1. **All MIDI dispatch is Lua's.** C++ parses bytes, does thru and takes the panics and
   the reset SysEx.
2. **Kernel size:** Lua source compressed in the kernel (raw deflate), with each module's
   bytecode, which is loaded instead of parsing the source (`LUA_BYTECODE=0` builds the
   sources only). The kernel limit is 8 MB (`KERNEL_MAX_SIZE`); the build prints what is left.
3. **Testing:** QEMU (a Pi 3) for the suite; real hardware is a Pi 4.
4. **Libraries:** an `lfs` shim and [`inspect.lua`](../src/lua/3rdparty/inspect.lua) only.
5. **Main loop:** pure Lua, no C++ note fast path; slow work in steps.
6. **No C++ note fallback:** it played notes untransformed (wrong, with a filter or tuning
   loaded); Lua is made robust instead.
7. **Accepted:** scripts have full access; SysEx script loading can be switched off.
8. **Not planned:** a general audio graph, sample-accurate events (64-frame blocks, 1.3 ms,
   are below audible jitter), performance SysEx (PCED: no checkable source for the
   layout).
9. **No Compute Module:** GPIO pins are 1 to 27 (0 and 1 are the HAT's own EEPROM bus; 0 is
   "none"). More pins only make a wrong number look right.
10. **A MIDI System Reset does not load the performance again:** some DAWs send one as they
   start or stop, and edits not saved would go. The action `perf_reload` does it on purpose.
11. **One FTP client at a time.** One that vanishes keeps the next waiting up to a minute: not worth
    a second worker's memory.
12. **The menu knob held for two minutes restarts the Pi** (the release's settings), though a
    miswired one could do it by itself: kept.
13. **An effect comes and goes over one chunk** ([`effects.cpp`](../src/core/effects.cpp), `Prepare`): turned on or off, the reverb's type, a panic. What it
    held is cleared once it is no longer heard, so nothing clicks. A panic clears the reverb and the delay, and they hear nothing for
    15 ms, in which the stopped notes end; the inserts are left alone, as another TG may be playing through them.
14. **The plate reverb runs at 44.1 or 48 kHz whatever the sample rate** ([`effect_plate.h`](../src/audio/effect_plate.h)): its lines are in samples, and it was half as
    long at 96 kHz and twice as long at 22.05. At 32 kHz it runs at 64, a quarter shorter than at 48: no halving or doubling comes nearer.
15. **The local network is trusted, and the Internet not reached** (`network.local_only`): one check, in the IP
    layer, and none in the services ([`src/net/README.md`](../src/net/README.md)).
16. **The box starts at the volume it was left at** (the user, 29 December 2026: "Remember volume"), and with what the menus set for the box (PCCH, Clock, the recorder's Mode and
    Saving): [`asleft.lua`](../src/lua/asleft.lua). Before, it always started quiet, at 27; now a new card does. A limit, `sound.start_limit` (64: -12 dB, 15 dB over a new card's), keeps a box
    turned up on one stage from starting painfully loud in another room; 0 is the old way. Of the settings file and what was left, the later counts: the file kept has the settings' value of
    then beside each. Written once the volume has stayed for 10 s and no note sounds, as a card may pause for seconds in a write.
17. **A game pad plays with no set-up** (the user, 29 December 2026): one who has nothing else ([P11](design/personas.md#p11-simone-with-a-game-pad-and-a-tv)) got on well in the menus and heard nothing.
    [`gamepad.lua`](../src/lua/gamepad.lua)'s header has what each control does. Why so: X is a chord (a C minor ninth), as one note says little of a sound; one press goes from sound to sound (LB, RB), as nobody finds
    Performance > Load first; only what is neutral at 0 is a default (bend, mod wheel, sustain, aftertouch), so a pad that lies there changes nothing. It is a chord, not a macro: the synth has eight macros.
    A control that a performance's or a script's matrix has for its source plays nothing by default, so no saved sound changes. A stick held through a change (a panic, another performance) does nothing until it was let go.
    A pad of no known mapping has the D-pad only: which of its buttons is X is not known.
