# Making a release

> **Read it** when the user asks for a release, and follow it from top to bottom.
> **State:** the checklist in force. Only here are the tranches `full` and `endurance` run.
> **In short:** all tests pass on the very commit, on the Pi 4 too; then what no script does (a cold boot under 1 s, the screen, the per-voice cost); the docs; the tag `lua-MAJOR.MINOR` on `main`; four zips by
> [`tools/package-release.sh`](../tools/package-release.sh); a look into them.
> **Who does what:** Claude always tags and packages (2 to 4), once the user has said that the release is ready to be made. Pushing and publishing (5) are the user's.

The script runs in WSL or Linux with the toolchains [`notes/build.md`](build.md) sets up. The kernels are built in a clone of their own on the Linux
file system (default `~/build/MiniDexed`).

## 0. To be quick

lua-1.7's checklist took a day on a slow computer, most of it in five runs of `full` (an hour each), each finding the next problem. So:

1. **`tools/check-setup.sh --fetch release` first.** A missing tool fails tests in words that point elsewhere, and a row that fails
   early (QEMU's kernel) leaves those after it NOT TESTED: the problems behind it are found an hour later.
2. **`tests/test.sh full` at once,** and the docs, the summary and the record (1.4 to 1.6, 2) while it runs: they need no processor.
3. **Mend each failure by running it alone,** not the row: the row's log ends with `FAILED: NAME...`; `tests/run-all.sh NAME...` for
   those in QEMU (after `qemu/build.sh`: the last row leaves no QEMU kernel), `SYNTH_CORE=NAME tests/run-core.sh` for a core, then one
   `full` for all the mends together. A test that fails once and then passes alone is not therefore flaky: one such was a real bug
   (a load that no chunk of audio saw left the output silent).

4. **The hunters and the personas come before the checklist,** if the user wants them: on 31 December 2026 both found faults in code that had passed every test, and each mend begins `full` again.
5. **Do not `deploy.py try` the commit by hand just before `full`** (or medium): its row `pi-kernel` refuses a build that runs already, and the Pi's other rows are then NOT TESTED. A trial that
   went well is installed, so a reboot does not help: another commit does, or that Pi's rows run alone afterwards.
6. **Any clean clone at the commit will do for `full`,** not only `~/build/MiniDexed-qemu`, which may hold another job's changes: look at its `git status` before you sync over it.

## 1. Before tagging

All of these must pass on the commit to be released (the head of the branch being released,
BRANCH below: now `main`):

1. **The tests,** light, medium and full ([`testing.md`](testing.md#the-tranches)), with the Pi 4 on the network and this computer otherwise idle:
   ```
   tr -d '\r' < tools/sync-to-build-clone.sh | bash -s -- ~/build/MiniDexed-qemu
   cd ~/build/MiniDexed-qemu && MINIDEXED_IP=... tests/test.sh full
   ```
   It must end with `test-full passed` and exit status 0: no failure, and nothing `NOT TESTED`. If something fails, mend it, commit, and begin again: what
   is quick to find is found first. Some 2 hours and a half with light and medium. Always all of the QEMU suite, whatever the host kernel said (the user, 27 December 2026).
   A core that is a `draft` is promised nothing but its run there ([`src/cores/README.md`](../src/cores/README.md)); one that is released (no longer a draft) also needs, on the
   Pi, [`chunkbench.lua`](../tests/hw/chunkbench.lua), [`notelag.lua`](../tests/hw/notelag.lua) and the notes under the CPU guard, and its voices heard.
2. **The long ones:** `MINIDEXED_IP=... tests/test.sh endurance` in the same clone, begun when full has passed: up to a day, most of it a night of [`endurance.py`](../tests/hw/endurance.py).
   It must end with `test-endurance passed`, and [`endurance.py`](../tests/hw/endurance.py)'s own report with no "a trial" ("incomplete" is no pass).
3. **The real hardware,** what no script does ([`notes/testing.md`](testing.md) for the tools and the rules):
   1. **Boot time:** with the release's card, after a cold boot (power off and on, not a
      reset), the console's `boot` command gives the boot's marks; the time is that of the
      start-up performance applied (Pi 4, with the release's card files). Aim for about
      800-850 ms (0.80 s on 18 December 2026, 0.85 s on the 24th). **Over 1 s: stop the release** and find out
      what is slower (compare the marks with the last release's) before going on.
      `boot` does not see what comes before the Pi's clock starts (4.2 s of it):
      [`tests/hw/boottime.py`](../tests/hw/boottime.py) times it all, from the reset (5.0 s on 24 December 2026).
   2. Spot checks:
      - serial MIDI in;
      - a script loaded over SysEx;
      - panic and reset;
      - every performance loaded;
      - **the per-voice cost:** [`tests/hw/synthbench.lua`](../tests/hw/synthbench.lua) on the Pi 4 (the
        command is at its top) gives ns a note a block for the release's kernel. Run it
        three times, and record the mean and the total hash in [`performance.md`](performance.md)'s
        table, against the last release's kernel in the same session. It is the
        reference that the next release's synth must not get slower than (its rule).

      - FTP and telnet;
      - **the HDMI screen** (a monitor on HDMI0, the card's `config.txt` as released):
        the dashboard at boot (and the splash, with `screen.splash` set); its Stats indicators (a DAC, an
        encoder once turned, an LCD); the menus from a PC keyboard (a value changed,
        undone, F1's help); the console and Shift+Page Up/Down on the log;
        `screen_off`/`screen_on`; the sound from the monitor (`sound.also_hdmi`) and the
        DAC together, with no dropouts. (lua-1.5: what needs a PC keyboard, the
        menus, the console and the paging, and the monitor's sound were not checked,
        for want of a keyboard and speakers there.)
4. **The patch editor:** its tests are in light. The release ships the
   committed [`patch_editor/site`](../patch_editor/site/), so it says so if the sound code changed since its engine was built:
   build it again ([`patch_editor/wasm/build.sh`](../patch_editor/wasm/build.sh)) and commit the result. ([`tests/host/generated.sh`](../tests/host/generated.sh) checks
   the schema.) The tests also fail if [`help.html`](../patch_editor/site/help.html) is older than
   [`docs/patch_editor.md`](../docs/patch_editor.md).
5. **The docs:** [`README.md`](../README.md) and [`docs/`](../docs/) must describe what the release does. What is new
   goes in [`docs/changes.md`](../docs/changes.md), with what to know when upgrading first; the README says what
   the whole thing does, for a newcomer.
6. **The summary:** with the checks' results, a few sentences describing the changes
   since the last release, in plain words (from [`docs/changes.md`](../docs/changes.md)), ready for the
   release's notes.

## 2. Merge and tag

Claude does this and the packaging (3, 4), always: do not leave them to the user as steps to type (the user, 31 December 2026). The user's word that the
release may be made comes first; only the push and the GitHub release are theirs.

```
git checkout main
git merge --ff-only BRANCH        # main has nothing of its own; else a merge commit
git tag -a VERSION -m "MiniDexed VERSION"
git checkout BRANCH
```

A tree with no `user.name` makes no tag ("empty ident name"). Give the last tag's (`git for-each-ref refs/tags/LAST --format='%(taggername) %(taggeremail)'`)
for the one command, as `GIT_COMMITTER_NAME` and `GIT_COMMITTER_EMAIL`. Commit nothing more to `main` until the package is made: the script wants the tag checked out.
If the build clone has not the tree's submodules, do not force it up to date before its `git status` was looked at: give the script another clean clone, the one that `full` ran in (`-c CLONE`).

**The record of what performances may have:** before the last commit, `luajit tools/released.lua . --write
VERSION` prints what is new since the last release (for the release notes) and adds it to
[`tests/host/released/record.lua`](../tests/host/released/record.lua). Commit that. From then on none of it may go or change its meaning.

**Version names:** `lua-MAJOR.MINOR`, e.g. `lua-1.0`; a release of fixes only adds
`.PATCH`, e.g. `lua-1.4.1`. The prefix keeps them apart from the
original project's tags. The name is shown on the display at boot, so it must fit in 16
characters.

**CI:** a push to `main` (or a pull request) runs the host tests and builds
the kernels, as the run's artifacts (`.github/workflows/build.yml`); it makes no GitHub release. A pull request's form is checked too
([`pr-form.yml`](../.github/workflows/pr-form.yml)).

**Pushing:** push `main` and the tag (`git push origin main VERSION`) only when the release
is to be published.

## 3. Package

```
tr -d '\r' < tools/package-release.sh | bash -s -- VERSION
```

The script must be run from the repository, with `main` checked out at the tag and a
clean working tree. With `-f` it packages whatever is checked out instead; the version
name then gets the commit's hash, for test builds. It works in this order:

1. **Sync:** copies the working tree into the build clone ([`sync-to-build-clone.sh`](../tools/sync-to-build-clone.sh)).
2. **Version stamp:** nothing to do: the boot text shows `LuaMiniDexed` and, under it,
   buildinfo's `stamp` ([`tools/buildinfo.py`](../tools/buildinfo.py), run by every build): the tag, as the tree is
   clean and at it.
3. **Kernels:** [`tools/build-hw-all.sh`](../tools/build-hw-all.sh) builds them for every Pi model in the clone, as
   `.github/workflows/build.yml` does: two of each, with every synth of [`tools/synths.sh`](../tools/synths.sh) for the card, and with the DX7 alone in `sdcard/dx7/`. This takes about half an hour. With `-k` the
   kernels already in `CLONE/sdcard/` are kept. Either way the script reads from each image which
   build it is (`tools/deploy.py build`), and stops at one of another.
4. **Card files:** `tools/stage-card.sh -b luaminidexed` stages the SD card's files, as
   CI does (CI without `-b`):
   - Circle's boot files, but for the Pi 4 family's firmware, a newer one (`Pi4Firmware` in
     the script, its files checked by their SHA-256; try any other on the Pi 4 first);
   - `config.txt`, and `cmdline.txt` (`usbspeed=full fast=true socmaxtemp=78`);
   - `performance.lua` (First Light, as bank 1, performance 1), and `minidexed.lua`, also as
     `minidexed.last-good.lua`: every default as a comment, and as code the release's settings (the
     user, 21 and 24 December 2026):
     - its hardware, `board = "luaminidexed"` ([`hwconfig/luaminidexed.lua`](../hwconfig/luaminidexed.lua)): a DAC on I2S, a 16x2 LCD
       on an I2C backpack at 0x27, two encoders as in the README's pinout, and a Pi 4's TG
       preset, `16x32x2x48`. One image serves every model, so that is the board's last line,
       `if platform.Model == 4 then ... end`;
     - a new user's, from [`stage-card.sh`](../tools/stage-card.sh): the network on (FTP and telnet off), always recording
       the last 15 minutes, the LCD's MIDI activity mark;
     - the screen on, and with it the sound to HDMI (`sound.also_hdmi`). `config.txt` has
       `disable_overscan=1` (a whole 1080p screen), and no `hdmi_force_hotplug` (no framebuffer
       without a monitor);
   - the board presets in `boards/`;
   - [`tools/ini2lua.py`](../tools/ini2lua.py) and [`schema.json`](../tools/schema.json), and [`getsysex.sh`](../tools/getsysex.sh);
   - the Soundplantage performances, converted to Lua, and their PDFs;
   - the Wi-Fi firmware;
   - our **template** `wpa_supplicant.conf` ([`src/config/`](../src/config/); Wi-Fi waits until its `my-ssid` is
     changed). Never use the one in `~/build/hw-cache`, which holds a real network's password;
   - `lua/library/` with the example scripts (the dashboard `hdmilayout` among them,
     for `screen.dashboard`), and `pictures/` (the logo, for `screen.splash`).

   Voice banks are left out, as in CI: [`getsysex.sh`](../tools/getsysex.sh) fetches them. This is decided, for
   licensing: they are Yamaha's factory cartridges, not licensed for redistribution. It
   costs nothing technically: banks load when first selected, the built-in ROM1A bank is
   bank 1 without them, and the bundled performances carry their own voices.
5. **Lua modules:** writes the module sources as an SD card copy
   (`src/lua/embed.py --sd`) into `lua-modules/`. Each one's last line lets the kernel tell whether it was
   edited: until then the built-in one is used. (`BUILD` and `MANIFEST` beside them are for the kernels of lua-1.6 and before.) With them, by the same script ([`tools/stage-extras.sh`](../tools/stage-extras.sh)): the
   examples, the documentation, and the tools that it tells users to run, in `tools/`. The host test `release` fails
   if the docs name a tool that is not there.
6. **SD card image:** makes a 7 GiB image (it fits any card sold as 8 GB) with one bootable
   FAT32 partition at 1 MiB, 32 KB clusters (recordings are saved fast: [`notes/recording.md`](recording.md)),
   labelled `MINIDEXED` (`tools/make-image.sh -p`), holding the card files. It boots every Pi
   model.
7. **Readme:** fills in [`tools/release-readme.txt`](../tools/release-readme.txt) with the version.
8. **Zips:** writes these to `OUT` (default `~/build/release/VERSION/`):
   - `MiniDexed-VERSION-image.zip`: the image, `README.txt`, [`docs/`](../docs/) (the user
     documentation, `docs/*.md`), `lua-modules/`, [`examples/`](../examples/) and `tools/`.
   - `MiniDexed-VERSION-files.zip`: the card files under `sdcard/`, `README.txt`,
     [`docs/`](../docs/), `lua-modules/`, [`examples/`](../examples/), `tools/` and [`patch_editor/`](../patch_editor/). These are for updating a
     card, or for formatting one yourself.
   - `MiniDexed-VERSION-editor.zip`: the patch editor alone, [`patch_editor/`](../patch_editor/): the
     committed [`patch_editor/site`](../patch_editor/site/) (as `site/`), [`serve.py`](../patch_editor/serve.py) (opens it in the browser) and a
     `README.txt` ([`tools/editor-readme.txt`](../tools/editor-readme.txt)). Before the zips, the script checks that
     [`help.html`](../patch_editor/site/help.html) is up to date and the site's files are all there.
   - `MiniDexed-VERSION-dx7-kernels.zip`: the kernels with the DX7 alone, and what they are for ([`tools/dx7-kernels-readme.txt`](../tools/dx7-kernels-readme.txt)).
     The readmes say each kernel's licence: with the electric piano the GPL version 3 only, without it version 3 or later. Say so in the release's notes too.
   - `minidexed-editor.html` and `minidexed-live.html`: the editor and its live page in one file each ([`tools/editor-single.py`](../tools/editor-single.py)), out of
     the zips, as the README and the docs send users to them. Their names have no version: each links to the other.
   - `SHA256SUMS.txt`.

## 4. Check the package

1. **Contents:** unzip the zips in a new directory. The image's partition must hold every
   `kernel*.img` (`mdir -i IMG@@1M ::/`). `minidexed.lua` must have what step 3.4 says (the
   script checks the network, the recorder and the board). `wpa_supplicant.conf` must be the template. In
   `minidexed-editor.html`, opened from the disk in Chrome, must play, and its link must open the live page. In
   the editor zip, `python3 patch_editor/serve.py` must open the editor too.
2. **Boot:** write the image to a card (or copy the files over FTP) and boot a Pi from it.
   It must show the version, play, and take a module copied from `lua-modules/`.
3. **The Docker image** ([`docker/README.md`](../docker/README.md)), from the tag: `docker volume rm minidexed-work`, then
   `docker/mdx --build card --pi 4` and `docker/mdx test light`. The card must boot a Pi 4 and play, and light must pass. The image is
   second-class: a failure here is mended in `docker/` alone, and does not hold up the release unless the user says so.

## 5. Publish (when wanted)

1. Run `git push origin main VERSION`.
2. Make a GitHub release from the tag, with the four zips, the two `.html` files and `SHA256SUMS.txt` attached and
   the first section of [`docs/changes.md`](../docs/changes.md) as its text.

## 6. After it

**Circle:** if upstream has made a release, move to it now, not before the next one of ours ([`upstream_patches.md`](upstream_patches.md#how-they-are-applied), To move to a newer Circle). Left for a year, it had
201 commits and 53 conflicts.
