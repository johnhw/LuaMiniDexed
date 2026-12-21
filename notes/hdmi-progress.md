# HDMI work: where it stands (to resume from)

**Merged into `main` (2026-12-21, 077736c); the `hdmi` branch is done with.** First written
on `hdmi` on 2026-12-19, after step 8b. The plan is in `hdmi.md` (stages 1-8,
the measurements in §9) and `hdmi-menu.md` (the on-screen menu and the status widgets:
the design, the user's decisions in §5, §10 and §10a, and the steps in §11).

**Now (2026-12-21):** steps 8a to 8e and the wishlist (the console, the keys strip, the
splash) are done, then two reviews and a bug hunt, then stage 7 on a real monitor ("On the
real monitor", below): the splash, the dashboard and the indicators were seen working
there. Not yet checked on the Pi: what needs a PC keyboard (the menus, console and paging
on the screen) and HDMI sound heard through a monitor. What is left: those checks, the
open problems at the end, and "Later". The sections in between are the history, kept for
the reasons behind things; names they give (branches, the Pi's state) may have changed
since.

## Done

| Commit | What |
|---|---|
| 13b13a1 | Stage 6: robustness (resets, odd arguments, floods, the API fuzz) |
| 9d3fb74, b7ed03e | `hdmi-menu.md`: the menu's widget design, the user's answers, the sample layout |
| bda54cb | 8a: 256 colours (16-bit cell attributes, xterm palette, `screen.define`, 256-colour pictures) |
| 73fa26e | the user's stretched layout, `hdmi-layout/pilayout-wide.{xp,txt,png}` |
| 2f32fdb | 8b: `lua/panels.lua`, a tree of splits and framed panels of widgets; test panels (731424CF, QEMU and the Pi) |
| bf8a119 | the sound to HDMI as well as the DAC (`sound.also_hdmi`, resampled to HDMI's clock; `hdmi-audio.md`); still to hear on a monitor |
| ec23537 | `main` merged in (2026-12-20: the engine speed-ups, the 1536-note budget) |
| 54aeae0 | 8c: `md_out_peak(channel, reset)`, `midi.counts` and `midi.device_count` (test meters 5DD5F2AA) |
| 90737b7 | panels in frames of their own, tiling exactly; `screen.box{ join = false }` (test panels 0AE0B3FD) |
| ed3607a | the user's design notes: margins for TV overscan (`screen.margin_x` 4, `margin_y` 2; C++'s default the same; `screen.area()`; an empty layout is now no panes, nil the default); the VU meter's dynamics in dB and seconds (instant rise, 20 dB/s fall, 1 s peak hold), `panels.output(ch)`; tests panels, screen (C5F6DC97), screenrobust (ED7C538F) |

Stage 7 (a real monitor): begun 2026-12-21, below.

## Parked (2026-12-19)

The user parked this branch to go back to `main`. It is tagged `hdmi-parked` (at the
commit that added this section). `hdmi` is 29 commits ahead of `main`, and nothing is merged.
To resume: `git checkout hdmi`, read this note, and start at "Next 1" below. If `main`
has moved on, merge or rebase `main` into `hdmi` first, then sync both build clones
and run the QEMU suite before going on.

State left behind:
- **The Pi** runs kernel `hdmi-audio4` (an `hdmi` build) with its own `minidexed.lua`
  and its normal `config.txt`. Put a `main` kernel on it before testing `main`.
- **The build clones** (`~/build/MiniDexed-qemu`, `~/build/MiniDexed`) hold `hdmi`
  sources; sync them from `main` before building `main`.
- **Backups:** `~/build/tgperf/card-config-before-hdmi.txt` (the card's `config.txt`),
  `~/build/tgperf/minidexed-card-before-hdmi-audio.lua` (its settings).
- **Not yet heard:** HDMI sound on a monitor (waits for the cable).

## Resumed (2026-12-20)

`main` was merged in, then 8c, the separate frames, the margins, the VU dynamics and
the lined-up indicators were done, each tested on its own in QEMU. The full QEMU suite
then ran (2026-12-20) and passed, apart from two expected changes, frozen: `test config`
(752B3843: the dump now has `screen.margin_x`/`margin_y`) and `test configlua` (EE87F379:
the merge kept `hdmi`'s; 106 checks, 0 failed). The default-screen suites were unchanged.

The Pi runs a `main` kernel (from the speed work), not an `hdmi` one.

The screendump demo is now kept at `~/build/tgperf/demo-panels.lua` (the panels test's
layout with moving sources). To take one: put it in the QEMU clone's `qemu/extra/`, run
`qemu/make-sd.sh`, remove `qemu/extra/` again (so the suite does not see it), then
`qemu/screenshot.sh -t 6 -i CMD OUT.png` with CMD
`lua loadstring(require('datafile').read('SD:/demo-panels.lua'))()` and `wait 60000`.

## Next, in order

Steps 1 to 5 below are done (2026-12-20); 6 is for later.

1. **Frames must never overlap (the user, 2026-12-19).** In 8b, neighbouring panels
   share a frame line (`panels.lua`'s `split` gives out `length + n - 1` cells and
   steps `at` by `size - 1`; `screen.box` then joins the lines, picking the nearest
   character where single meets double). Change this so that each panel has its own
   whole frame, with the parts tiling the screen exactly (`length` cells; `at` steps
   by `size`). This means no joins between panels and no mixed corners. Then:
   - update test panels: the geometry strings, the "frames joined" checks (corners
     instead), every pane column that moves, and the hash;
   - update `docs/configuring.md` (Panels), `hdmi.md` §9.12 and `hdmi-menu.md` §10;
   - take a QEMU screendump (`scratchpad/s8b/demo8b.lua` is lost when the scratchpad
     goes; it is the panels test's layout with moving sources, run from the console
     with `lua loadstring(require('datafile').read('SD:/demo8b.lua'))()`).

   If "overlap" meant something else, ask the user before going further.
2. **8c, the missing sources:**
   - the master output's L and R peaks: C++, read and reset by Lua, like `md_tg_peak`;
   - MIDI activity per channel and per input: counters in `midi.lua`;
   - SysEx received: a flag or count.
3. **8d, the menu on the screen:** the outline (`hdmi-menu.md` §6), its value widgets
   (§2, reusing `panels.bar_runs`, since `screen.bar_runs`), the keys (§3), `menu.set_value`, the
   `menu.shown` hook, and undo (§4). **Done in four commits (2026-12-20):**
   - ddddc7f: the engine: `menu.value_at`, `editing`, `set_value`, `nudge`,
     `set_default`, the hook `menu.shown`; test menuvalue. (Since the review of
     2026-12-20: `menu.value([r])` for `editing`, `menukeys.nudge` and
     `menukeys.set_default`; `screen.bar_runs` for `panels.bar_runs`.)
   - bc5f42f: `menuview.lua` and `panels.menu` (the outline; inline too); `menu.list`;
     test menuview. A view reads only the items in view and redraws an item only when
     it changes: about 30 ms a redraw in QEMU (about 1.4 ms on the Pi, by the 22x of
     the box joins), at most every 10 frames and after each menu write.
   - 4b87e7d: `menukeys.lua` (the keys while a view is shown; the number field with
     the editor's arithmetic); Ctrl never plays; test menukeys.
   - 5df9fa2: undo and redo (Ctrl+Z, Ctrl+Y; actions `undo`, `redo`); test menuundo.
   - part 5 (the user: before 8e): Ctrl+F search and a long choice's list (one
     picker, `menuview.picker`, fed by `menu.choices()`: a list's items, a value's
     named steps, a bank's voices, the banks, the performances, the performance
     banks); names typed (`menu.text`, `menu.set_text`; voice names undone as a
     step); detent ticks (`bar_runs`'s ticks); key repeat (in `pckeyboard.lua`,
     `RepeatDelay` 400 ms, `RepeatEvery` 50 ms); Device and Response now value records
     (named choices). Test menupick; menuview re-frozen (ticks, Device's choices).
     Found on the way: any menu redraw (Update) while a voice name was edited put
     its cursor back to 0 (the encoder's too); an Update now keeps it while the name
     is unchanged.
   The demo is `~/build/tgperf/demo-menu.lua` (a menu panel, an inline one and a log).
   The full QEMU suite passed after part 4 (2026-12-20). A new timing note ("the Lua
   watchdog fired") appeared once in the ui run, whose traces matched: perhaps the
   checkpoint a performance loaded from the menus now takes; check on the Pi in 8e.
4. **8e, the user's layout, full screen:** as a script, following
   `pilayout-wide.txt`. The Configuration panel is new; Stats is wider. Take
   screendumps, then run it on the Pi.
   - e40fd3e: `examples/scripts/hdmilayout.lua` (a prototype, the user: it will
     change). Columns 60 | 56 | the rest: Audio (30) beside OSC over MIDI (30), with
     Lua output under them; the title (7 rows) over the menu; Stats beside Network
     (30), with Configuration under them. Then a full-width Keyboard row (the 88-key
     strip, §12.2, below) and the System log (12 rows).
   - The console (§12.1) is to take the Lua output panel. Until then the script wraps
     `print` to show its lines there too: every Lua log line has the source "lua", so
     a source filter cannot pick out prints. (`logging.set_level` puts the plain print
     back.)
   - The MIDI log is from `midi.after` (so not the PC keyboard's notes, which skip the
     hooks), the OSC log from `osc.message`; both keep the newest 24 and print ten
     times a second, so a flood costs little. CPU is the longest audio chunk lately as
     a share of a chunk's time (meaningless in QEMU: over 1000%).
   - Test examples checks it (AC704D0E): the panels, a note on, a CC and a note off in
     the MIDI log, a print in the Lua output, and print and the layout as before after.
   - The full QEMU suite passed (2026-12-20), but for `debug` once ("4 notes, 5 released"),
     run while the Pi kernel built beside it: three runs alone passed.
   - On the Pi (kernel `hdmi-8e`, the HDMI config.txt for the tests, then the card's own
     put back): tests examples (AC704D0E, as QEMU), panels (F26ADB76, as QEMU), menuview,
     menupick, menukeys, menuundo, menuvalue all pass. The menu tests' hashes differ from
     QEMU's and from run to run there: the card's banks and performances, 32 TGs, and
     one boot for them all (in QEMU each has a boot of its own).
   - Costs on the Pi: `hdmi.md` §9.12's end. The worst Lua tick 2.2-3.9 ms with the
     layout (1.4 ms without), the rest the GC; once 36 ms just after the first load
     after a boot. `md_cpu_clock(0)` is 1 ms (the firmware): the Clock value reads it
     every 5 s (it was `cpuguard.state()`, 3 ms, every 50 frames).
   - No watchdog notes on the Pi in any of this.
   - The 88-key strip (§12.2), done first of the wishlist: `panels.keys` and its source
     `panels.notes` (every TG, a channel's or a list of TGs), from a new C++ call,
     `md_tg_notes` (a TG's 128 notes' states and levels in one call, under its lock;
     the key, not the transposed note). A piano in 2 rows or more (white keys 3
     columns at 188 wide, black keys over the gaps, a half block after each key), or
     one row when narrow. The layout's Keyboard row is 5 rows (3 inside). Colours:
     down green, held by a pedal blue, sounding after the key came up amber by level
     (a held note's level is 150-180 here). Test `keys` (69E2691E): the layout, the
     colours, writes only on changes, a broken source, md_tg_notes on real notes
     (pedal, transpose, two TGs).
   - The Lua console (§12.1, as planned there): `lineedit.lua`, `screenconsole.lua`,
     `panels.console()`, `console.eval` (shared with the serial `lua` command),
     `pckeyboard.focus` and F12. `logging.set_level` now keeps a wrapper of print
     (since: `logging.lua` owns `print`, with the hook `print (text)`; F12 is the
     action "console").
     The layout's Lua output panel is the console. Test `screencon`.
   - Themes (the user: the grey looked muted), kept apart from the layout (the
     user): `lua/themes.lua`, applied by `panels.theme(name)` before a layout's
     widgets are made, `panels.colour(role)` (since: `panels.set_theme(name)`, applied
     at show time to widgets made before, `panels.theme()` its name, `panels.role`). `plain` (as before), `midnight` (navy),
     `neon` (purple, pink, cyan), `ember` (charcoal, amber, teal: the user's choice,
     the default); each an accent a panel, the menu's and the keys' colours. Seven
     colours of their own (`screen.define`, the top greys' places); unloaded, the
     layout puts the palette back (`screen.reset()`). Test `themes`.
   - Rearranged (the user): Title over a shorter Configuration in the middle column
     (beside Audio and OSC/MIDI, 23 rows); the Lua console across the left and middle
     columns below; the menu on the right under Stats and Network.
   - The splash (§12.3): `screen.splash`, the Mercury logo (`examples/pictures/logo.lua`,
     130 x 10, the user's choice from the generator's fonts in `notes-local/ansi`),
     centred, 8 rows down, faded in from white (ease-in, t^2 over 1 s) and held
     0.5 s, at power on before the sound starts (the user's call): the kernel calls
     `screen.boot_splash()`, C++ `md_screen_fade` animates the palette. Scripts keep
     `screen.splash` (held with `md_screen_freeze`, no fade). Test `splash`.
     `tools/ans2png.py` draws `.ans` files in the screen's font and gives their sizes
     in cells. (Since: 129 x 10, `tools/ansi2lua.py` trimming a picture to the columns
     it writes.)
   - The Title panel shows the name as a picture: Dreadlock (`examples/pictures/
     title.lua`, 50 x 3, since 49, the user's choice), tinted by the theme (`title`,
     `title_shade`), with `panels.picture(art, { align, colours })`.
   - Panels switched off and on by name (the user): `panels.disable/enable/enabled/
     disabled` (since: `panels.enabled(name)`, `panels.set_enabled(name, on)`). Off: frame and "(off)" title, blank inside, no panes, no widgets, prints
     dropped; laid out again at once; holds for later layouts. The layout's MIDI and
     OSC hooks check `P.enabled`. Test `panelsoff` (F7F88664).
   - Stats: "Missed", the sound device's underruns since the first chunk
     (`circle-sound-underruns.diff`, `md_audio_underruns`), red above 0. In QEMU it
     climbs (the emulator is not real time); the Pi's is the one to read.
   - Backups of the card before 8e: `~/build/tgperf/before-8e/` (kernel, config.txt,
     minidexed.lua). The Pi keeps the `hdmi-8e` kernel.
5. **Wishlist** (`hdmi-menu.md` §12, the user, 2026-12-20): the on-screen Lua console
   (§12.1: a key combination focuses it; live Lua with a line editor and history); an
   88-key keyboard strip coloured by each key's state (§12.2: done, under 8e above); a splash screen for the
   first half second of booting, if set (§12.3: done, under 8e above).
6. **Later:** `tools/rex2lua.py` (`hdmi-menu.md` §9). The scratchpad converters this
   would be based on were `xp2lua256.py` and `xp2txt.py`. A `.xp` file is gzip: an
   int32 version, an int32 layer count, then per layer the width, the height, and
   cells column by column (a uint32 glyph, fg RGB, bg RGB; transparent bg is FF00FF).

## Review and bug hunt (2026-12-20)

A review of the whole branch (commit "Review of the hdmi branch"), then a bug hunt on
the branch `hdmi-bughunt` (merged into `hdmi`). The hunt: five read-only hunters (keys and focus, panels and their sources, the
screen natives and the separation, the C++ console, the HDMI sound), a UI fuzzer,
and runs on the Pi.

**The UI fuzzer** (`tests/fuzzui.lua`, `tests/run-fuzz.sh ui [SECONDS [SEED [PER]]]`; not
in `run-all.sh`): random keyboard reports (held keys, modifiers, rollover, F12, typing
at the console with nothing that sets or calls), MIDI notes, and the layout turned over
under it (the examples, panels on and off, themes, fps, margins, splashes, hostile
panels: sources giving NaN, inf, huge strings, tables, errors whose `__tostring` throws,
bad geometry, a keys source writing out of range). Then: no trap (Esc, F12, Home: a
note key plays), a canary widget beside the hostile ones still updating, no note held
after a panic. Runs on the Pi too (`lua require("tests.fuzzui").start(60, 1, 3)`).

**Fixed:**
- **The keyboard:**
  - A rollover report (0x01-0x03) cut the held notes and fired the held keys again.
  - A key whose handler threw was pressed again at every report.
  - Duplicate codes gave two note ons.
  - An orphaned number field sent the next key to the LCD's actions.
  - The console's F12 and print hook became the script's that caused a relayout.
  - An edit that changed nothing emptied redo.
  - A menu too narrow to draw still took the keys.
- **Panels:**
  - Each widget is drawn and updated under its own pcall; one that throws or is slow
    (`panels.SlowMs` 20, `fault.SlowTimes` 3) is stopped and said once. Before, any error
    cancelled the one task and froze every panel.
  - The task now outlives a System Reset (`keep`).
  - `show` runs as the layout's owner, refuses re-entry from a widget, and on an error
    leaves the setting's layout, not half a layout.
  - `set_theme` puts the old theme back if the relayout fails; `set_enabled` puts the
    switch back.
  - The screen.layout hook can no longer throw.
  - A keys widget with a script's source gets Lua tables, not raw `uint8_t[128]`: an
    index out of range corrupted memory.
  - VU levels are clamped (one inf held the meter at the top for good), bars clamped
    (NaN).
  - Long strings are cut before the cells are made.
  - Geometry options, headings and titles are checked when the widget is made.
  - Trees deeper than 32 are refused (a tree holding itself).
- **`hdmilayout`:** it failed at most screen widths (the fixed column sizes, scaled, did
  not sum). On the Pi's 192x60 screen it showed nothing.
- **Screen:**
  - `md_screen_fade` worked until the first frame, after the scripts had run; it now
    stops after the boot's splash.
  - Pictures are capped (1 MB, 1e6 instructions: the splash runs before the synth exists).
  - `blit` on a gone pane drew into another pane.
  - The splash time is clamped (2^32 ms wrapped to 0).
  - `print`'s hook stayed off for good after a `__tostring` error.
- **C++ console:**
  - The log drain is bounded (a flood from another core held up the main loop).
  - A frame draws a row at least (a tight budget drew nothing).
  - A freeze not drawn within 2 s is let go.
  - A copy whose DMA IRQ never came is cancelled after 200 ms (`copies_lost`; the
    screen froze for good).
  - The history counters are compared by difference (2^32 wrap).
- **Separation:** `pckeyboard` no longer requires `menukeys`. `menukeys` puts itself in
  `pckeyboard.menus` when `panels.menu` loads it, so the PC keyboard and MIDI need
  nothing from the screen side.
- **HDMI sound:**
  - The drift loop's integral is kept as the correction at a refill. Each dry spell
    wound it further the wrong way, so a main device about 400 ppm or more slower
    than HDMI (PWM at 176400 on a Pi 4) left HDMI dropping out for good. This was
    verified in the hunter's 30-minute simulation. `drift-test`'s slow-device cases
    had the wrong sign (the main device faster, not slower), so they passed without
    the fix; since the second review they run both ways, and without the fix 5 fail.
  - HDMI is skipped when its queue would be longer than a second (Circle asserts it:
    the boot halted at 8000 Hz with big chunks).
  - `md_audio_hdmi`'s `running` is `IsActive()`.
  - The resampler's position is clamped.

**Tested:**
- **QEMU suite:** the full suite passed on the branch except `parse`, which is flaky
  (about 1 run in 4). Its synth lines can gain a TG release at a channel change,
  because `GetVoiceCount` counted key downs the audio core had not yet applied, even
  with their key up queued behind. Fixed in the second review: it counts the keys down
  as the waiting events will leave them (6 runs of 6 pass).
- **QEMU targeted:** the UI tests, screenfault and the three fuzzes (now `run-fuzz.sh`,
  `run-fuzz.sh api`, `run-fuzz.sh ui`; several seeds) passed.
- **The Pi, 1080p forced:**
  - Tests screen, splash, screenrobust, screencon, screenlua, panels, panelsoff, keys,
    themes, menupick, menuview and meters passed. screenrobust failed only after
    `test screen` in the same boot: the screen test put back the old blue panic
    colour, now fixed.
  - Two 60 s UI fuzz runs: no errors, no trap; the longest pass was 97 ms (below,
    late note-ons); memory steady.
  - With hdmilayout shown, a relayout (theme, margins) costs about 10 ms, switching a
    panel off and on about 20 ms, loading the example 16 ms, and the panels' frame
    0.7 ms.
  - HDMI sound with I2S: dry 0, refused 0, +5 ppm.

**Known, not changed:**
- **Late note-ons:** on the Pi the main loop's longest pass under the UI fuzz was 97 ms
  (the late-note-on limit is 100 ms). It comes from performance loads the keys start,
  which `main` has too, not from the screen. In QEMU the limit is often passed (a slow
  host).
- **`md_tg_notes`:** it takes each TG's render lock at the frame rate, as every note
  event does. A snapshot published by the audio core would avoid it.
- **`sound.also_hdmi`:** it defaults to on whenever the screen is on. That is a policy
  for the user.
- **Panic drawing:** a panic on an audio core draws the panic screen while core 0 may
  be inside a frame (a garbled panic screen at worst).
- **Hunters' minor items:** see the scratch reports. Relative typed values ("+5") fail
  when the value prints with an exponent; End on Voice Bank does nothing; a repeat
  keeps its first modifiers; place ids wrap after 65536 layouts.

## Second review (2026-12-20)

A second review of the branch (from c5659b8), by area: the C++ screen console; the
HDMI sound and the other natives; the Lua screen side (screen, the console, hooks,
config); the panels and the two layout examples; the menus and the PC keyboard; the
tools, tests and docs. Its brief, the user's: duplication, hard-coding, awkward or
redundant APIs, `coding.md` applied, simple readable code; the audio and MIDI never to
fail for a UI bug, nor the rest to depend on the screen. The fixes were made on a branch
per area, then joined (dbd664a); the tests and docs last.

**Bugs found and fixed:**
- A relayout (a theme, a margin typed at the console) dropped the console's focus, so
  the next keys played notes. It keeps the keys now.
- `panels.keys { source = panels.notes { ... } }` never worked (the source was given
  Lua tables: "err" every frame). A widget placed twice was ticked at one place's
  coordinates, its dynamics twice as fast: refused now. A bar's label went through code page 437 twice; a NaN count kept an indicator
  lit; the panels' own hooks became a script's when the script loaded panels first.
- After a transpose change with notes sounding, the keys widget and `md_voice.note`
  were wrong (the key was worked back from the transpose; now it is the key Dexed
  keeps).
- `GetVoiceCount` counted queued key downs whose key up was queued behind them: the
  flaky `parse`. It counts keys net of the events waiting now.
- `drift-test`'s slow-device cases had the wrong sign and passed without the fix they
  were added for; both signs now.
- The menus' undo captured the whole performance inside a key's event (28 ms on average,
  45 ms at worst on the Pi with 32 TGs). A program, bank, Randomize or All TGs' change
  keeps each TG's own inverse now, and a performance load's checkpoint is taken by the
  load job.
- C++: a freeze drawn on its deadline frame was cancelled, not held; unregistering the
  log's line handler cleared its parameter first.

**Changed:**
- **Panels:** options are data per kind (unknown options and wrong kinds refused,
  numbers clamped); times in ms (`every`, `hold`; the menu's `refresh`); renamed
  `column_width` (indicators) and `recolour` (picture); `panels.picture` gives nil and
  why; themes colour panels by role (`roles`; `themes.Default`; a theme's `panels` only
  for one layout's own); errors through `fault.call` and `fault.slow`
  (`fault.SlowTimes`); a stopped widget leaves its script loaded.
- **Screen:** `screen.layout()` (or nil) is the setting's layout; `screen.Aligns` and
  `screen.indent` shared with panels; `pane:page(nil)` follows the log; `screen.list`
  gone; `md_screen_layout(nil, 0)` valid; `md_test_screen_hash` (was `md_screen_hash`).
  The screen's times are its own: `md_screen_info.total_us`, the console's `stats` has a
  `screen:` line, and `md_loop_info` lost `screen_worst`, `screen_total` and
  `screen_busy`. `core/screeninfo.h` holds the shared structs, so the console no longer
  includes the Lua API. One DMA chain starter; the freeze is a state.
- **Owners:** `hooks.as(owner, fn, ...)` replaces seven hand-written owner swaps; owner
  `false` is MiniDexed's own (`hooks.on`, `actions.register`); the console's action and
  print hook are made once, and `actions.unregister` went; `cpuguard.last`.
- **Menus and keys:** one `value_screen` for thirteen handlers; sources carry their
  choices; menukeys' keymaps are tables (`ListKeys`, `ListShortcuts`, `ValueKeys`,
  `PickerSteps`, `SearchKey`); the number field and picker are `lineedit`s (`max`);
  `pckeyboard.AltActions`, the keypad's Enter selects, `fault.call` per press;
  `menu.UndoRun` in ms; `menuview.Pictures`, `SwitchNames`.
- **HDMI sound:** one word for each thing (the device takes chunks, the queue has dry
  spells); `CDriftResampler::SmoothFill` is the one fill formula, the test's too.
- **Tools and tests:** `tests/lua/screentest.lua` (a screen test puts the screen back
  even when it fails); one fuzz runner, `tests/run-fuzz.sh [api|ui]`, each fuzz's
  report giving the verdict; host tests found by glob; the code page's tables written
  by `tools/cp437.py`; `examples/pictures/make.sh`, checked by the `ansi` host test;
  `test screen`'s frame count allows for frames a busy host made skip.

Re-frozen, for new or renamed checks: keys, themes, screencon, menukeys, menuundo. Every
other hash, cells and pixels, is as before.

**Results:** the full QEMU suite passes (14 min). Also, all 33 scripts that have a `#!`
line are now executable in git (before, only the build clones' sync made them so).
`panels` has a slowness test now (a widget that is too slow is stopped, its neighbour
goes on); `fuzzui` raises `panels.SlowMs` while it runs, so a busy host does not stop its
widgets. The Pi 4 (HDMI config) passes the screen, panels, keys, themes and menu tests and
`fuzzui` for 60 s: nothing thrown, no notes left down, longest pass 69 ms (was 91–97),
no dry spells or lost copies. Program up costs 0.4 ms (was 9 ms on average, 27 ms at
worst); a performance capture costs 23 ms, now in the load job. Relayouts are about 25%
slower (theme 14–17 ms, margin 17.5 ms, set_enabled 27 ms), because each widget's
update now runs under `fault.call`. That is accepted, since relayouts are rare. `debug`
failed once (an extra key down in the demo), then passed 6 runs in a row: timing on a
busy host.

**Left:** `splash_row`; cleaning the DrawRow span (QEMU cannot show it); a binary search
for code page 437; whether a stopped widget should go in `hooks.failed`.

## Features (2026-12-20)

Asked for after the second review, built by an agent per area, then reviewed (two
reviewers) and the findings fixed. Each is configurable and has its own tests.

- **`ui.input` hook:** someone at the controls ("control": a button, encoder or MIDI
  button, before its action) or the PC keyboard ("keyboard": a report with a key down;
  not a key up, nor the empty report some keyboards send when plugged in). true: used up.
- **The synth's state on the dashboard:** a Synth panel in hdmilayout (performance, tempo,
  "TGs in use/all", a row per TG: channel, voice, volume, pan, notes sounding), made with
  a new generic `panels.table` (columns of values, a row for each of a count; a cell is
  formatted and drawn only when its value changes). More rows than fit: it pages itself
  every `page` ms, and by hand with Alt+Page Up/Down (actions `table_page_up`/`down`,
  `panels.page`), which holds it for `hold` ms; the range shows ("21-30/64"). Pi 4, 32 TGs:
  a refresh 99 us every 250 ms, a page turn 0.4-0.6 ms.
- **A heart in Stats:** lit for `HeartMs` at each beat, from the tempo (also when stopped).
- **The dashboard on by default:** `screen.dashboard` (default "hdmilayout", a script in
  `SD:/lua/library/`; "" none), loaded by `screenui.dashboard` through `scripts.choose`
  (slots: `scripts.held`, shared with the performances' `need`). Not loaded without a
  screen, in safe mode (quietly), or when a script of the card has laid the screen out
  itself; a dashboard that cannot be shown fails its load (Problems). Pi 4: 18-20 ms to load.
  The release card now has `pictures/` (the splash logo and the title).
- **Blanking the screen:** `screen.blank_after_ms` (0: never, the default); actions
  `screen_off`, `screen_on`, `screen`. Blank, the console draws black once and then
  nothing, copies nothing (`CScreenConsole::Blank`, `md_screen_blank`); panels skip their
  widgets; the log keeps logging. Controls, PC keys, menu events and MIDI wake it (and
  act as usual); `screenui.GraceMs` after a blanking action, input does not.
- **Paging the system log:** Shift+Page Up/Down (actions `log_page_up`/`down`,
  `log_follow` on Shift+End), back to following after `screenui.HoldMs`; a "paged back N
  rows" mark. Both pagings: positive pages forward. A key whose action has nothing to do
  (no log, no table) falls through to what it does without the modifier (program
  up/down); the menus' editors (picker, number field, name) keep every key.
  `pckeyboard.Bindings[mods]` and `BeforeMenus[mods]` replace the seven key tables.
- **A welcome on the LCD:** `display.welcome` ("MiniDexed"; `\n` splits lines; "" none),
  centred, shown until the first control or PC key, which only ends it; nothing else
  draws over it; the HDMI menu panel shows it too. With nobody to see it (no display, no
  menu view) the first input acts. Boot problems replace it.

The QEMU card turns the dashboard and the welcome off (`qemu/make-sd.sh`), so the older
tests' screens are as before; `test dashboard`, `test welcome`, `tests/run-welcome.sh` and
`test screenblank` turn them on.

## On the real monitor (2026-12-21)

Stage 7 began: the Pi 4 on a monitor (HDMI0; a replug was needed before it was seen).
Fixed or added from what the user saw, each checked on the Pi; the QEMU suite run after
(below):

- `screen.splash_white_ms`: white before the splash fades in (the monitor took seconds to
  show the signal); the Pi's `minidexed.lua` has 5000.
- `CScreenConsole::Flush` before the USB start: the dashboard no longer shows its top
  half alone for 1.5 s.
- The heart lined up with the stats (`panels.indicators` `label_width`); log panes'
  `source_width` (a 12-column source, wrapped rows under the text); the SSID in the
  Network panel (`net.ssid`, `src/patches/hostap-wpa-ssid.diff`: a QEMU build needs
  `--full` once).
- Menus: the TGs under Tone, in groups of 8; `menu.go`/`menu.path` keep `/TGn/...`.
  Stats lost TGs/Poly; SysEx lost "Received".
- **The help page** (`src/lua/help.lua`, F1; "F1 for help" in the dashboard's title):
  the PC keyboard's keys and the basics of the menus and the console. Esc, Enter or F1
  close it; other keys do nothing meanwhile (a knob or button still works the menus).
- The TG table pages only by hand (Ctrl+Page Up/Down); idle TGs (no notes) are grey
  (`panels.table`'s `row_fg`). The demo plays through `midi.input` (device "demo"), so
  the MIDI hooks and the MIDI log see its notes (accepted by the user).
- **Log lines in place** (`pane:print`/`panel:print`'s key): a line with the same key as
  the pane's last takes its place, so a swept control (an OSC address, a CC, bend,
  aftertouch) changes on one line in the MIDI and OSC logs; anything between starts a
  new line.
- **Device indicators** in Stats (`hardware.lua`): Rotary1/Rotary2 lit once a detent or
  the switch came from them; LCD if the display answers on I2C (an HD44780 on GPIO or an
  ST7789 on SPI cannot be asked); DAC if one answered on I2C as the sound started
  (`md_audio_dac`; a PCM5102A has no I2C). Test: `tests/lua/hardware.lua`.

**QEMU (2026-12-21):** a quick review fixed the key's hash (true FNV-1a) and wrapped
rows' indent with `source_width` 0. The suite's changes were all from the above: the
menu walks (Tone: lcd, display and menu lines; synth lines and performance files
unchanged), `knobs` and `welcome` (Tone first), and the hashes of menuview, screenblank,
screenlua, screenrobust and welcome, re-frozen. Tests updated: examples (the heart's
place), menuview (the path's rows: Tone, `TG1-8` with more than 8 TGs, `TG1`), screen
(wrapped rows indented), and debug (a demo note queued as the stopping note on came is
counted). The QEMU clone needed its Circle `logger` and `soundbasedevice` files reset
before `--full` (older versions of two patches were in it). Then merged to `main`.

**Keep the help page up to date.** Any change to a key (`pckeyboard.Bindings`,
`BeforeMenus`, `menukeys.lua`'s keys, `lineedit.lua`'s, `screenconsole.lua`'s) or to how the
menus or the console are used needs the same change in `help.Pages`. It holds only how to
use the screen: nothing of the menus' structure or the Lua API, which will change.

## Open problems

- **Flaky QEMU timing:** the Lua watchdog notes appear in the menu, fuzz and screenfault
  runs (the host is busy; these are notes, not failures). The screen's frame-rate check
  now allows for frame times a busy host made it skip.
- **Floods:** they hit the console's cell limit.
- **Real monitor:** stage 7 done but for a PC keyboard and the monitor's sound (above); the look is the user's to judge.
- **Log lines:** the file and line are not shown; this is unplanned.
- **Slow redraw in QEMU:** `screen.box`'s joins take about 48 ms of a panels redraw
  there (2.2 ms on the Pi): slow only in QEMU, so left.

## Working notes

- **Sync a build clone before building it:**
  `tr -d '\r' < notes/sync-to-build-clone.sh | bash -s -- ~/build/MiniDexed-qemu`.
  `~/build/tgperf/mk.sh NAME` builds the Pi kernel from `~/build/MiniDexed`, which
  needs its own sync. Forgetting that sync once put an old kernel on the Pi.
- **Lua tests are found automatically** (`tests/lua/*.lua`). A test that logs a Lua
  error on purpose goes in `tests/lib.sh`'s `inkernel_errors_ok` list, as `panels` does.
- **Pi:** put `config.txt` with the HDMI settings (1080p forced) for screen tests, then
  put the card's own back (`~/build/tgperf/card-config-before-hdmi.txt`) and reboot.
  It was restored after 8b.
- **Text and code page 437:** `screen.text` reads UTF-8, so raw code page 437 bytes
  need `screen.raw`.
