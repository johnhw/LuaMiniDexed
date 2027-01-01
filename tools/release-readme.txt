MiniDexed @VERSION@ (Lua edition)
@UNDERLINE@

MiniDexed turns a Raspberry Pi into an FM synthesizer of DX7-like tone
generators: 1 to 64 (8 by default on a Pi 2 or 3, 16 on a Pi 4 as this card
is set up, 32 on a Pi 5; more than 32 is experimental). Each can play another
synth in the DX7's place: a sampler, an electric piano, drums and more (TG
menu, Synth; docs/configuring.md, Other synths). In this edition, everything apart from the sound engine (the menus,
MIDI handling, settings, performances) is written in Lua. You can change it, or
add to it, by putting Lua files on the SD card. No rebuilding is needed.

Built from commit @COMMIT@ on @DATE@.

There are four zips:

  MiniDexed-@VERSION@-image.zip   an SD card image: all you need to play
  MiniDexed-@VERSION@-files.zip   the same card's files, for tinkering, and
                                  the patch editor
  MiniDexed-@VERSION@-editor.zip  the patch editor alone
  MiniDexed-@VERSION@-dx7-kernels.zip
                                  kernels with the DX7 and no other synth, to
                                  copy over the card's: its README says what for

The image is complete. Write it to a card, put the card in the Pi and play:
the program, settings and performances are on it, and the Lua code is built
into the program. The files zip is for updating a card without erasing it,
using all of a big card, or choosing what goes on the card yourself.

The image and files zips also hold this README, the documentation (docs/),
the source of every built-in Lua module (lua-modules/, to change the code),
example scripts (examples/scripts/), and the tools the documentation tells you
to run on a computer (tools/, for Python 3): live.py for live coding,
lua-sysex.py for scripts and settings over MIDI, deploy.py for files over the
network, and more. "python3 tools/live.py --help" says how each is used.

The patch editor edits whole performances in a web browser, with the Pi's own
sound engine. Open minidexed-editor.html in Chrome or Edge: it is a download of
its own in the release, and in patch_editor/ in the files zip and the editor
zip. Its Help tab explains the rest.


1. Make the SD card
-------------------

A. From the image (the easiest way; this erases the card)

   1. Unzip MiniDexed-@VERSION@-image.zip.
   2. Write MiniDexed-@VERSION@.img to a microSD card of 8 GB or more with one
      of these (the image is 7.5 GB, nearly all of it empty: writing takes
      5-15 minutes, as the tools write every byte):
      - Raspberry Pi Imager (https://www.raspberrypi.com/software/): under
        the operating systems choose "Use custom", pick the .img file, then
        pick the card and write it. If it offers OS customisation, say "No":
        it does not apply.
      - balenaEtcher (https://etcher.balena.io/): "Flash from file", pick the
        card, then "Flash".
      - On Linux or macOS, with dd. Make sure /dev/sdX is the card: dd will
        overwrite whatever disk it is given.
          sudo dd if=MiniDexed-@VERSION@.img of=/dev/sdX bs=4M conv=fsync
   3. The card has one FAT32 partition of 7.5 GB named MINIDEXED, with room
      for hours of recordings. The rest of a bigger card is left unused,
      which is fine. To use the whole card, or a card smaller than 8 GB, copy
      the files instead (B).

B. From the files (for tinkering: to update a card, or to use the whole card)

   1. Format the card as FAT32. Cards of 64 GB or more come formatted as exFAT,
      which the Pi cannot boot from; Raspberry Pi Imager's "Erase" option
      formats one as FAT32. For recordings, choose 32 KB clusters
      ("allocation unit size") if you can; small clusters make saving a
      recording slow:
      - Windows (cards up to 32 GB): format X: /FS:FAT32 /A:32K /Q
        (larger cards: a FAT32 formatting tool, as Windows will not)
      - macOS: sudo newfs_msdos -F 32 -c 64 -v MINIDEXED /dev/rdiskNs1
        (diskutil list shows N; unmount the card first)
      - Linux: sudo mkfs.vfat -F 32 -s 64 -n MINIDEXED /dev/sdX1
   2. Unzip MiniDexed-@VERSION@-files.zip, and copy everything inside its
      sdcard/ folder to the root of the card.
   3. When updating a card, your own minidexed.lua, performance.lua,
      performance/, sysex/ and wpa_supplicant.conf are overwritten if you copy
      over them. To keep them copy only the kernel*.img files, and lua/library/
      and boards/ (docs/quickstart.md, Updating to a newer release).

Then, on the card:

   - Choose your hardware in minidexed.lua, a text file. The card is set up
     for the pinout in docs/wiring.md (a DAC on I2S, a 16x2 LCD on an I2C backpack at
     0x27, two encoders) by one line in minidexed.lua, board =
     "luaminidexed", which names the file boards/luaminidexed.lua. If your
     board has a file there too, put its name in that line. Else add your own
     settings at the end of minidexed.lua, which count over the board's:
     sound.device = "pwm" for the headphone jack or "hdmi" (a Pi 5 needs a
     DAC), display.type, controls.encoders.
   - It starts quiet: sound.master_volume = 64 there starts it louder.
   - Copy your own DX7 banks to sysex/voice/ or browse a collection in
     sysex/library/. See docs/quickstart.md, More sounds.
   - For Wi-Fi, put your network's name and password in wpa_supplicant.conf,
     and your country's two letters after country= (with the wrong one the Pi
     may not join). The network is on, and waits for that. RTP-MIDI is on too;
     FTP, telnet and OSC each have a switch in minidexed.lua.
   - If you built the hardware yourself, add debug.walkthrough = true: it
     tries each part with you and finds wrong wires (docs/wiring.md).
   - The last 15 minutes played are always in memory: Record, Save in the menus
     writes them to the card or a USB drive (docs/quickstart.md).

Put the card in the Pi, plug in a USB MIDI keyboard and the audio, and power on.

Older versions' minidexed.ini and performance .ini files are not read. Convert
them with tools/ini2lua.py (Python 3), for example:
    python3 tools/ini2lua.py sd /path/to/the/card


2. Changing the Lua code
------------------------

The Lua modules are built into the kernel, and the card's lua/ folder starts
out empty. Anything you put in it takes over from what is built in.

   SD:/lua/scripts/NAME.lua   your own scripts, loaded at boot (note filters,
                              new menu items, actions, ...). They can also be
                              sent over MIDI SysEx while playing. This is the
                              usual way to add things.
   SD:/lua/startup.lua        run once, before anything else starts
   SD:/lua/NAME.lua           a copy of a built-in module, edited: it replaces
                              that module (e.g. menu/layout.lua for the menu layout)

To change a built-in module:

   1. Find it in lua-modules/ in the zip. Keep its folder: lua-modules/menu.lua
      goes to SD:/lua/menu.lua, and lua-modules/menu/notes.lua goes to
      SD:/lua/menu/notes.lua.
   2. Copy it to the card's lua/ folder.
   3. Edit the copy on the card with a text editor. Leave its last line as it
      is: by it the kernel can tell that you edited the rest.
   4. Restart the Pi.

Copy only the modules you change: each one read from the card adds a little to
the boot time.

A copy that you did not change is not used: the kernel's own module is, also
after an update. An edited one is still used then, with a warning in the log.

If a module or script on the card fails, MiniDexed uses the built-in one and
logs the error, so a mistake cannot stop it from playing. A mistake in a
setting, a performance or a script is shown on the display a few seconds after
boot, the menu's Problems item lists them, and the log is written to
minidexed.log on the card. A reset in safe mode
(the reset button held for 3 seconds, if you have one, or the safe reset over
MIDI SysEx) ignores the card's Lua files altogether.

Small changes need no copied module: many modules' constants can be set from
minidexed.lua, for example
    modules = { pckeyboard = { Velocity = 90 } }

examples/scripts/ has complete scripts to start from: examples/scripts/README.md
says what each does. Copy one to SD:/lua/scripts/ to try it.

Documentation (docs/ in the zip; plain text, any text editor reads it):
   docs/quickstart.md       prepare a card, connect and play your first sound
   docs/troubleshooting.md  fix common problems and find the logs
   docs/features.md         see what you can do with the instrument
   docs/performances.md     save sounds, split and layer, or set up a gig or DAW
   docs/wiring.md           pinout, controls and wiring checks
   docs/lcd_guide.md        wiring walkthrough prompts for a small display
   docs/segments.md         connect and set up HT16K33 segment displays
   docs/playing_together.md tunings, drones, loops and several players
   docs/configuring.md   how to use the settings, the menus, performances,
                         voices, operator waves, response curves, modulation
   docs/settings.md      every setting in minidexed.lua, its default and range
   docs/using_lua.md     scripts, hooks, the module API
   docs/lua_api.md       the Lua functions at a glance
   docs/live_coding.md   changing scripts while you play
   docs/patch_editor.md  the browser patch editor (patch_editor/ in the
                         files and editor zips); docs/editor_format.md is
                         its files
   docs/changes.md       what changed, release by release


3. Licences
-----------

MiniDexed is free software under the GNU GPL, version 3 or any later version,
but for its electric piano (src/cores/epiano/engine, after Frodhes), which is
under version 3 only. So the kernels on this card, which have it, are under
version 3 only, and so is the patch editor's sound engine; the kernels with the
DX7 alone are under version 3 or later, and so is one you build without it
(notes/build.md in the source: https://github.com/johnhw/MiniDexed, the tag
@VERSION@). MiniDexed uses Circle, circle-stdlib and LuaJIT, reSID (the SID) and
TinySoundFont (the sampler), which are under their own licences. The Raspberry Pi firmware files are covered
by LICENCE.broadcom. The performances in performance/ are from Soundplantage
(https://github.com/Banana71/Soundplantage).
