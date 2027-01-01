# How it got here

> **Read it** to learn when and why something was done, what the user decided then, or where an old plan is. Nobody needs it to change the code: the subject's note says what is so now.
> **State:** a record, added to in a line or two for each large piece of work.
> **In short:** a fork of upstream MiniDexed (probonopd's, 3f0fb34) of 15 November 2026, not followed since, as the changes are too wide to merge either way. In December 2026 all but the sound went to Lua, then came the features, speed,
> the synth cores, and three rounds of review and hunt. Releases are the `lua-*` tags.

The releases: `git tag -l --format='%(refname:short) %(creatordate:short)' 'lua-*'`.

## December 2026

| When | What |
|---|---|
| 8-15 | **The move to Lua,** in eleven steps (`lua-plan.md`, [below](#the-old-notes)): each part checked against the C++ it replaced, then the C++ removed. Scripts, hooks, resets, a scheduler, curves; the ini files replaced |
| 8-15 | **Features on the way:** the original's quirks and many of upstream's issues fixed; microtuning, new effects, the modulation matrix, MIDI learn, the telnet console; then the operator waves. A pass on a real Pi 4 found what QEMU could not |
| 16-17 | **The patch editor:** feasibility, three mock-ups with the user's comments, then the rest |
| 19-21 | **The HDMI screen:** panes, panels, the menus, a console, the dashboard; two reviews and a hunt; seen on a real monitor, merged on the 21st (077736c) |
| 19-20 | **Speed:** about a fifth less time a note; up to 64 TGs |
| 21-22 | **A bug hunt** overnight, then a run without the user: its fixes, kernels tried before they are installed (`deploy.py try`), game controllers, the DX7II's features, algorithms from Lua |
| 22-23 | **Filters, morph waves, feedback loops; recording,** with MIDI, patches and USB drives |
| 23 | **A code review of everything** (below); the editor's Phone layout |
| 23-24 | **The quick path** for the DX7's algorithms: a third less time a note, the output the same ([`performance.md`](performance.md)) |
| 24 | **The overdrive; oversampling** of the TGs, 2 to 32 times ([`oversampling.md`](oversampling.md)) |
| 24 | **`boot.mode`:** the SD card locked for a whole boot (`readonly`), and `iron` for the stage ([`design.md`](design.md)) |
| 24 | **C++ read against the Lua-first rule** ([`design.md`](design.md#the-split), The split): mDNS, the display's set-up and two smaller things to Lua |
| 24 | **A bug hunt of everything,** in a day: 13 reports (190 findings: by reading, on hosts' harnesses, in QEMU, on the Pi 4), then nine fixers in clones of their own, merged and tested as one. The worst: a client that hung up halted the Pi, as did a USB MIDI keyboard's first key; no display had been started since the morning. The Pi 4 then found what no other test could: a Wi-Fi lock that kept it off the network |
| 25 | **The synth core apart from the rest** ([`core-design.md`](core-design.md#what-is-whose)), then described by data ([`core-design.md`](core-design.md)): the plan in five versions, after a study of other formats, tried in a clone and by a fresh reader; the SID, the sampler and the DX7 as such cores; the synth asked over MIDI ([`remote.md`](remote.md)) and the editor's live page |
| 26 | **A review of the cores** and a trial by someone who had only the notes: the faults found, mended. **A synth for each TG** ([`core-design.md`](core-design.md#a-synth-for-each-tg)); envelopes, LFOs and routes for each note, in the host ([there too](core-design.md#what-moves-each-note)). The Pi kept to its own network ([`design.md`](design.md)). A README in every folder, links, [`architecture.md`](architecture.md) |
| 26 | **`boot.mode` as a table of capabilities** ([`bootmodes.lua`](../src/lua/bootmodes.lua)), with `lockdown` and `headless-lockdown` ([`design.md`](design.md#the-boots-modes), The boot's modes) |
| 26-27 | **A code review and a bug hunt of everything, and one round of fixes for both:** 233 findings by 21 reviewers and 160 by 15 hunters, who ran the real source against made-up controllers, cards, networks and players, and the whole of Lua on the real engine; then twelve fixers in clones of their own. The worst: work lost by an undo and a save, a PC keyboard with a key down that halted the Pi when it was unplugged, a sampler's filter that ran away, a worn card that could not be read any more, a hang that restarted the Pi for ever. New in the tests: Circle's whole USB stack and the Wi-Fi supplicant in a made-up world (`xhci`, `wpa`), the menus and the performances whole (`menus`, `perfs`), what a note obeys in every synth (`cores`) |
| 27 | **All of a synth core in its own folder,** its submodule and our diffs too (`upstream/`, `patches/`), the same machine code; tests that keep it so, and that no two cores define the same thing ([`synthcores.md`](synthcores.md)) |
| 27 | **A review for complexity** and what followed: tests in a kernel that runs on the computer ([`tests/hostkernel`](../tests/hostkernel/README.md)), every made file by one generator, the settings, the TGs' state and the menus each in one form ([`open.md`](open.md#under-way-fewer-ideas-the-same-features-from-27-december-2026) has what is left). The DX7's engine our own code; Circle 51.1.1 ([`upstream_patches.md`](upstream_patches.md#the-move-to-circle-51)). The tests in four tranches |
| 27 | **The card in RAM** (`boot.sdram`: [`design.md`](design.md#the-card-in-ram)) |

## January 2027

| When | What |
|---|---|
| 1 | **Stages 16 to 36 of [the plan for lua-1.8](plan-1.8.md),** then the docs and the oldest code read again |
| 1 | **A bug hunt of everything,** before lua-1.8: five hunters, 57 faults, none that a hunter saw halt the Pi. The worst: a second finger on a slider of the patch editor ended saving without a word; a pack installed from a drive hid a performance of the user's that had the same number; a loop's save that a pulled drive cut short could not be made again whole. The reports are in `~/build/hunt-2027-01-01/`, not in the repository. The Pi then showed that a panic did not silence the analogue synth: the host's test had chunks of 256 frames only, and the Pi has 128 |
| 1 | **A code review of all that is new since lua-1.7,** by four reviewers the same day: 55 findings. The worst: a System Reset during an Install from a drive ended it for good, which a mend of that day had brought in; a TG soloed and then muted left every TG silent. A reviewer's "nobody calls it" was wrong once: an example script does. The reports are in `~/build/review-2027-01-01/`, not in the repository |

## The code review of 23 December 2026

Of 21cffd1, by eleven reviewers, one an area; about 140 findings, nearly all fixed, by ten
agents in branches of their own (b06a773, 57a51c8). The reports are in
`~/build/review-2026-12-23/`, not in the repository.

**The worst of them:**
- **Work lost.** An aborted or failed loop recording's save threw the take away. An undone
  performance load left the other file for Save to overwrite. A Save dropped the TGs past
  this Pi's count and the data of scripts not loaded. The editor dropped the key curve,
  random pitch and pitch EG settings from every file.
- **The sound.** The plate reverb had never been modulated. CC 7 or 11 undid a held
  modulation of the volume. The CPU guard's cap outlived a full reset. mki and opl clicked
  where a voice was struck again.
- **Tests that hid things.** `test robust` had been compared with an empty file since the
  15th. [`qemu/build.sh`](../qemu/build.sh) kept an old Circle when a patch changed.

**The user's decisions:**
- A System Reset puts the tuning back to the settings'. What a script sets with `config.set`
  goes back when it is unloaded. At hook points that only tell, `true` stops nobody.
- Every script's algorithm is an extended one. `screen.theme` is a setting.
- FTP's `QUIT` closes and `SITE REBOOT` reboots. The guard on `wpa_supplicant.conf` is a plain
  check of the name, against reading it and renaming it.
- A recording is saved in small steps always. A loop whose save failed waits with the take.
- The menus' tree is a table (`layout.Menus`): a card's own copy of [`menu/layout.lua`](../src/lua/menu/layout.lua) has to
  be made again.
- The editor keeps eight TGs and carries the others unedited.
- The host tests run in CI. The ini converter's output is frozen.

## The plan of 25 December 2026

Eleven stages, from three outside reviews, built on 25 and 26 December: the library, soft layers, modulation (macros), CMSIS replaced, the
delay in time, TGs from another performance, RPN and NRPN, the editor's library, a synth core from the menus, the pad core; and
in between a venue EQ, an example for motor faders, SH1106 displays, an instrument list for DAWs. **Decided then:**

- The search of the library stays at once, not in steps: 13 ms at most for 41,664 voices. It takes 250,000 at most (80 ms).
- The library is apart from the numbered banks: numbers given by the synth would move as files come and go, and a
  program change would then play another sound.
- No more effects for now (a phaser, a flanger).
- Not now: a controller's own integration (Arturia), more than eight TGs in the patch editor, patches grouped by sound.

## The old notes

The plans, logs and progress notes were folded into these files, and are whole in git:

| To read | Command |
|---|---|
| the HDMI plan, stage by stage, the menu's design, the progress log | `git show 0e9bb7c:notes/hdmi.md` (`hdmi-menu.md`, `hdmi-progress.md`, `hdmi-audio.md`) |
| the editor's brief and plan | `git show 0e9bb7c:notes/patch_editor.md` (`patch_editor_plan.md`) |
| recording's plan and wishlist | `git show 0e9bb7c:notes/recording.md` (`recording-wishlist.md`) |
| the synth wishlist, and the plan of the 22nd | `git show 0e9bb7c:notes/synth-wishlist.md` (`plan-2026-12.md`) |
| the move to Lua | `git show db474ca:notes/devplan.md` (`lua-plan.md`, `refinements.md`, `debug_plan.md`, `hw-test-pass.md`, `waveforms-plan.md`) |
| the shelved plan for algorithms | `git show e7510f4:notes/algorithms-plan.md` |
| the plan of 25 December | `git show acd9d88e:notes/plan.md` |
| how the DX7 was taken apart from the rest | `git show 203f7057:notes/divorce.md` |
| the synth core's plan, step by step, its trials and reviews | `git show 203f7057:notes/core-spec.md` |
