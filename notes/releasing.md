# Making a release

A release is a tag on `main` and three zip files made from it by
`tools/package-release.sh`. The script runs in WSL or Linux with the toolchains
`notes/build.md` sets up. The kernels are built in a separate clone on the Linux
filesystem (default `~/build/MiniDexed`), as for hardware testing.

## 1. Before tagging

All of these must pass on the commit to be released (the head of the branch being released, BRANCH below: now `main`):

1. **The QEMU suite:**
   ```
   tr -d '\r' < notes/sync-to-build-clone.sh | bash -s -- ~/build/MiniDexed-qemu
   cd ~/build/MiniDexed-qemu && qemu/build.sh && qemu/make-sd.sh && tests/run-all.sh
   ```
   It must end with `ALL PASSED`.
2. **The host tests:** `tests/host/run.sh`, run in the QEMU build clone. It must end
   with none failed and none skipped (a skipped test did not run: the Synth_Dexed
   submodule is not checked out). Among them, the schema must be current
   (`tools/schema.json`, which `ini2lua.py` reads).
3. **The real hardware** (`notes/testing.md` for the tools and the rules):
   1. Put the kernel on the Pi with `tools/deploy.py try` (`kernel` if someone can
      power-cycle the Pi).
   2. Run `tests/hw/run-hw.sh`. It puts the current in-kernel tests, the example scripts
      and (for the run only) the tests' start-up performance on the card first, and puts
      the card's own settings and performance back after. Every test must match QEMU's,
      except the ones the card's own files explain (listed in `testing.md`).
   3. **Boot time:** after a cold boot (power off and on, not a reset), the console's
      `boot` command gives the boot's marks; the time is that of the start-up
      performance applied (Pi 4, with the release's card files). Aim for about
      700-800 ms (0.80 s on 18 December 2026). **Over 1 s: stop the release** and find out
      what is slower (compare the marks with the last release's) before going on.
   4. Spot checks:
      - serial MIDI in;
      - a script loaded over SysEx;
      - panic and reset;
      - every performance loaded;
      - the CPU load test (`tests/hw/load.sh`);
      - **the per-voice cost:** `tests/hw/synthbench.lua` on the Pi 4 (the
        command is at its top) gives ns a note a block for the release's kernel. Run it
        three times, and record the mean and the total hash in the table below. It is
        the reference that the next release's synth must not get slower than
        (`notes/synth-wishlist.md` §5).

      - FTP and telnet;
      - **the HDMI screen** (a monitor on HDMI0, the card's `config.txt` as released):
        the splash, then the dashboard at boot; its Stats indicators (a DAC, an
        encoder once turned, an LCD); the menus from a PC keyboard (a value changed,
        undone, F1's help); the console and Shift+Page Up/Down on the log;
        `screen_off`/`screen_on`; the sound from the monitor (`sound.also_hdmi`) and the
        DAC together, with no dropouts. (lua-1.5: what needs a PC keyboard, the
        menus, the console and the paging, and the monitor's sound were not checked,
        for want of a keyboard and speakers there.)
4. **Every Pi model builds:** `notes/build-hw-all.sh ~/build/MiniDexed` (after syncing the
   clone). The QEMU suite builds only the Pi 3's kernel and the hardware pass the Pi 4's;
   the Pi 5's has its own drivers (lua-1.1's I2C did not compile there until fixed).
5. **The patch editor:** `patch_editor/tests/run.sh` must pass. The release ships the
   committed `patch_editor/site`, so if the sound code (`src/audio`, `src/core`, the
   Synth_Dexed patches) or the settings' schema changed since its engine was built,
   rebuild it first (`patch_editor/wasm/build.sh`; `tests/host/editor-schema.sh` checks
   the schema) and commit the result. The tests also fail if `help.html` is older than
   `docs/patch_editor.md`.
6. **The docs:** `README.md` and `docs/` must describe what the release does.
7. **The summary:** with the checks' results, a few sentences describing the changes
   since the last release, in plain words (from README's "What's new"), ready for the
   release's notes.

## 2. Merge and tag

```
git checkout main
git merge --ff-only BRANCH        # main has nothing of its own; else a merge commit
git tag -a VERSION -m "MiniDexed VERSION"
git checkout BRANCH
```

**Version names:** `lua-MAJOR.MINOR`, e.g. `lua-1.0`; a release of fixes only adds
`.PATCH`, e.g. `lua-1.4.1`. The prefix keeps them apart from the
original project's tags. The name is shown on the display at boot, so it must fit in 16
characters.

**CI:** a push to `main` (or a pull request) runs the host tests and builds
the kernels, as the run's artifacts (`.github/workflows/build.yml`); it makes no GitHub release.

**Pushing:** push `main` and the tag (`git push origin main VERSION`) only when the release
is to be published.

## 3. Package

```
tr -d '\r' < tools/package-release.sh | bash -s -- VERSION
```

The script must be run from the repository, with `main` checked out at the tag and a
clean working tree. With `-f` it packages whatever is checked out instead; the version
name then gets the commit's hash, for test builds. It works in this order:

1. **Sync:** copies the working tree into the build clone (`sync-to-build-clone.sh`).
2. **Version stamp:** nothing to do: the boot text shows `LuaMiniDexed` and, under it,
   buildinfo's `stamp` (`tools/buildinfo.py`, run by every build): the tag, as the tree is
   clean and at it. After the build the script checks that the stamp is the version.
3. **Kernels:** builds them for every Pi model (`RPI=5 4 3 2 1`) in the clone, as
   `.github/workflows/build.yml` does. This takes about 20 minutes. With `-k` the
   kernels already in `CLONE/sdcard/` are kept; they must have been built from the same
   tree.
4. **Card files:** `tools/stage-card.sh -b luaminidexed` stages the SD card's files, as
   CI does (CI without `-b`):
   - Circle's boot files;
   - `config.txt`, and `cmdline.txt` (`usbspeed=full fast=true socmaxtemp=78`);
   - the default `minidexed.lua` (network off) and `performance.lua` (First Light, as
     bank 1, performance 1). The card's `minidexed.lua` has the release's hardware (the
     user, 2026-12-21), each setting in its place: the board preset
     `hwconfig/luaminidexed.lua` (a DAC on I2S, a 16x2 LCD on an I2C backpack at 0x27,
     two encoders as README's pinout) is its one source. The screen is on, and with it
     the sound to HDMI (`sound.also_hdmi`). `config.txt` has `disable_overscan=1` (a
     whole 1080p screen), and no `hdmi_force_hotplug` (no framebuffer without a monitor);
   - **a Pi 4's TG preset: `TG32 48kHz`** (`engine.preset`, `lua/tgpresets.lua`) in
     default image builds (the user, 2026-12-21). One image serves every model, so the
     shipped `minidexed.lua` sets it for a Pi 4 only:
     `if platform.Model == 4 then engine.preset = "TG32 48kHz" end`, the last line of
     the board preset, appended to the card's copy; `src/config/minidexed.lua` (made by
     `tools/export-schema.sh`) leaves `engine.preset` nil;
   - the board presets in `boards/`;
   - `tools/ini2lua.py` and `schema.json`, and `getsysex.sh`;
   - the Soundplantage performances, converted to Lua, and their PDFs;
   - the Wi-Fi firmware;
   - Circle's **template** `wpa_supplicant.conf`. Never use the one in `~/build/hw-cache`,
     which holds a real network's password.
   - `lua/library/` with the example scripts (the dashboard `hdmilayout` among them,
     for `screen.dashboard`), and `pictures/` (the splash).

   Voice banks are left out, as in CI: `getsysex.sh` fetches them. This is decided, for
   licensing: they are Yamaha's factory cartridges, not licensed for redistribution. It
   costs nothing technically: banks load when first selected, the built-in ROM1A bank is
   bank 1 without them, and the bundled performances carry their own voices.
5. **Lua modules:** writes the module sources as an SD card copy, with `BUILD` and
   `MANIFEST` (`src/lua/embed.py --sd`), into `lua-modules/`. They come from the same
   tree, so `BUILD` matches the kernels. After a kernel update, unedited copies give way
   to the new built-in modules.
6. **SD card image:** makes a 7 GiB image (it fits any card sold as 8 GB) with one bootable FAT32 partition at 1 MiB, 32 KB clusters (recordings are saved fast: `notes/recording.md`),
   labelled `MINIDEXED` (`tools/make-image.sh -p`), holding the card files. It boots every Pi model.
7. **Readme:** fills in `tools/release-readme.txt` with the version.
8. **Zips:** writes these to `OUT` (default `~/build/release/VERSION/`):
   - `MiniDexed-VERSION-image.zip`: the image, `README.txt`, `docs/` (the user
     documentation, `docs/*.md`), `lua-modules/` and `examples/`.
   - `MiniDexed-VERSION-files.zip`: the card files under `sdcard/`, `README.txt`,
     `docs/`, `lua-modules/`, `examples/` and `patch_editor/`. These are for updating a
     card, or for formatting one yourself.
   - `MiniDexed-VERSION-editor.zip`: the patch editor alone, `patch_editor/`: the
     committed `patch_editor/site` (as `site/`), `serve.py` (opens it in the browser) and a
     `README.txt` (`tools/editor-readme.txt`). Before the zips, the script checks that
     `help.html` is up to date and the site's files are all there.
   - `SHA256SUMS.txt`.

## 4. Check the package

1. **Contents:** unzip the zips in a new directory. The image's partition must hold
   every `kernel*.img` (`mdir -i IMG@@1M ::/`). `minidexed.lua` must have
   `enabled = false` for the network, give a Pi 4 the `TG32 48kHz` preset (step
   3.4), and have `device = "i2s"`, `type = "hd44780"` and `i2c_address = 0x27`. `wpa_supplicant.conf` must be the template. In the
   editor zip, `python3 patch_editor/serve.py` must open the editor and play.
2. **Boot:** write the image to a card (or copy the files over FTP) and boot a Pi from it.
   It must show the version, play, and take a module copied from `lua-modules/`.

## 5. Publish (when wanted)

1. Run `git push origin main VERSION`.
2. Make a GitHub release from the tag, with the three zips and `SHA256SUMS.txt` attached and
   the readme's first section as its text.

## The per-voice cost of each release

`tests/hw/synthbench.lua` on a Pi 4 (24 voices, 16 notes each, 500 blocks of 64 frames,
at the card's sample rate): ns a note a block, the mean of three runs or more. Measure it
for each release (step 1.3.4), against the previous release's kernel on the same Pi at
the same time, as the Pi's figures drift a little from day to day.

| Release | ns a note a block | Hash | Measured |
|---|---|---|---|
| lua-1.4.1 | 2236 (2226-2242) | 350aa0e4 | 2026-12-22, a kernel built from the tag |
| lua-1.5 | about 1861 | (350aa0e4) | not measured itself: its kernel doesn't come up as a trial boot on the test Pi. f1c484b (after lua-1.5, the same Synth_Dexed patches) 1857-1864, 2026-12-22 |
| main c0369ac (not a release) | 1867 (1862-1876) | 350aa0e4 | 2026-12-22, after the synth wishlist's sections 1-4 |

lua-1.4.1 to lua-1.5: synth-dexed-speed.diff and newlib at -O2 (`testing.md`).
