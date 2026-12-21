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
2. **The host tests:** `for t in tests/host/*.sh tests/host/*/*.sh; do bash $t; done`,
   run in the QEMU build clone: the waves, tx81z and logwaves tests need the Synth_Dexed
   submodule, which is checked out only there (elsewhere they print "skipped"). The schema
   must be current (`tools/schema.json`, which `ini2lua.py` reads).
3. **The real hardware** (`notes/testing.md` for the tools and the rules):
   1. Put the kernel on the Pi with `tools/deploy.py kernel`.
   2. Put the current in-kernel tests on the card:
      `tools/deploy.py put-dir tests/lua lua/tests`. The card keeps the last run's copies,
      which may call names that have since changed. Put the example scripts there too
      (`tools/deploy.py put-dir examples/scripts examples`: `test examples` loads them
      from `SD:/examples`), and, for the run only, the tests' start-up performance
      (`tools/deploy.py put tests/data/performance.lua performance.lua`, the card's own
      kept first and put back after). A performance such as First Light sets its own
      effects, curves and voice tables, and `chorus`, `delay`, `reverb`, `fx`,
      `modmatrix`, `opstore`, `extsysex` and `smoke` then differ from QEMU.
   3. Run `tests/hw/run-hw.sh`. Every test must match QEMU's, except the ones the
      card's own files explain (listed in `testing.md`).
   4. **Boot time:** after a cold boot (power off and on, not a reset), the console's
      `boot` command gives the boot's marks; the time is that of the start-up
      performance applied (Pi 4, with the release's card files). Aim for about
      700-800 ms (0.80 s on 18 December 2026). **Over 1 s: stop the release** and find out
      what is slower (compare the marks with the last release's) before going on.
   5. Spot checks:
      - serial MIDI in;
      - a script loaded over SysEx;
      - panic and reset;
      - every performance loaded;
      - the CPU load test (`tests/hw/load.sh`);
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

**CI:** a push to `main` (or a pull request) only builds the kernels, as the run's
artifacts (`.github/workflows/build.yml`); it makes no GitHub release.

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
2. **Version stamp:** in the clone only, the boot text shows `MiniDexed` and the version
   instead of `Loading...`. This edits `src/lua/display.lua` and `src/core/userinterface.cpp`,
   as CI does.
3. **Kernels:** builds them for every Pi model (`RPI=5 4 3 2 1`) in the clone, as
   `.github/workflows/build.yml` does. This takes about 20 minutes. With `-k` the
   kernels already in `CLONE/sdcard/` are kept; they must have been built from the same
   tree and stamp.
4. **Card files:** stages the SD card's files as CI does:
   - Circle's boot files;
   - `config.txt`, and `cmdline.txt` (`usbspeed=full fast=true socmaxtemp=78`);
   - the default `minidexed.lua` (network off) and `performance.lua` (First Light, as
     bank 1, performance 1); in the card's `minidexed.lua` the script sets the release's
     hardware (the user, 2026-12-21): `sound.device = "i2s"` (a DAC), `display.type =
     "hd44780"` with `hd44780.i2c_address = 0x27` (a 16x2 LCD on an I2C backpack), two
     encoders as README's pinout (the menus on 5, 6, 13; the volume on 12, 16, 26, a press
     mutes); the screen is on, and with it the sound to
     HDMI (`sound.also_hdmi`). `config.txt` has `disable_overscan=1` (a whole 1080p
     screen), and no `hdmi_force_hotplug` (no framebuffer without a monitor);
   - **a Pi 4's TG preset: `TG32 48kHz`** (`engine.preset`, `lua/tgpresets.lua`) in
     default image builds (the user, 2026-12-21). One image serves every model, so the
     shipped `minidexed.lua` sets it for a Pi 4 only:
     `if platform.Model == 4 then engine.preset = "TG32 48kHz" end`. The script appends
     this line to the card's copy; `src/config/minidexed.lua` (made by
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
   `MANIFEST` (`src/lua/embed.py --sd`), into `lua-modules/`. They come from the stamped
   tree, so `BUILD` matches the kernels. After a kernel update, unedited copies give way
   to the new built-in modules.
6. **SD card image:** makes a 256 MB image with one bootable FAT32 partition at 1 MiB,
   labelled `MINIDEXED`, holding the card files. It boots every Pi model.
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
9. **Clean-up:** syncs the clone again, which takes the stamp out.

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
