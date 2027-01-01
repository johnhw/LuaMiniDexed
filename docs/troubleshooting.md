# Troubleshooting LuaMiniDexed

Pick the symptom you have now. If the problem began after changing
settings, check **Problems** or copy the log before editing the card
again. Use a spare card if you need to try a fresh image.

| What happens | Where to start |
|---|---|
| A note, loop or arpeggio will not stop | [Stop the sound quickly](#stop-the-sound-quickly) |
| The display shows a sound but nothing comes out | [The Pi starts but I hear no sound](#the-pi-starts-but-i-hear-no-sound) |
| There is no welcome, or the Pi keeps restarting | [The Pi will not start or keeps restarting](#the-pi-will-not-start-or-keeps-restarting) |
| A display, knob, pedal or USB device does not work | [A display or control does not work](#a-display-or-control-does-not-work) |
| Sounds or scripts on a USB drive do not appear, or a sampler is silent | [Sounds from a USB drive or from samples are missing](#sounds-from-a-usb-drive-or-from-samples-are-missing) |
| The sound is wrong, or my changes vanish | [The wrong sound plays or a save does not stick](#the-wrong-sound-plays-or-a-save-does-not-stick) |
| The recorder stops the sound, or I can't find a take | [A recording is missing or interrupted](#a-recording-is-missing-or-interrupted) |
| I can't connect over Wi-Fi or from the editor | [The Pi is unreachable](#the-pi-is-unreachable) |
| I need the error message or want to ask for help | [Read the logs and ask for help](#read-the-logs-and-ask-for-help) |

## Stop the sound quickly

- **Release the sustain pedal** and try the panel's panic control. On the
  standard two-knob setup, hold the **volume** knob. On boards that assign
  panic to **Back**, hold that button. Those work while the panel is locked too.
  Every box also has **Panic** in the main menu. On a computer keyboard press
  **Ctrl+C**, and on a supported gamepad **Start**.
- **If each key goes on until you play it again,** the TG's **Drone** is on. Turn it
  **Off** in the TG's menu. A panic ends the notes, but leaves Drone on.
- **From MIDI**, send **All Sound Off** (CC 120) if your controller or DAW
  can send it. Ordinary **All Notes Off** (CC 123) can leave sustained notes
  sounding, and does not end a drone. Stop any sequencer that is still sending notes.
- If the sound continues, turn down the amp. Restart the instrument once any
  saves have finished. If it has crashed, give it time to restart on its own
  so it can write a [crash log](#read-the-logs-and-ask-for-help).

## The Pi starts but I hear no sound

1. **Check the audio path.** Use a known working lead and powered speakers,
   an amp, or the unit's headphone output. Find the output your card is
   configured for. The release preset uses the I²S DAC. On supported models
   the Pi's headphone jack needs `sound.device = "pwm"`. For HDMI audio,
   the screen must have speakers or an audio output. A Pi 5 can show the
   HDMI dashboard but cannot send HDMI audio in LuaMiniDexed. A Pi 1 or Zero
   sends it only with `sound.device = "hdmi"`.
   [Output settings](quickstart.md#other-sound-outputs)
2. **Check the level and mute.** On a new card the level starts low.
   Turn up the volume knob slowly (turning up also unmutes), or open
   **Master Volume** in the menu. Check the amp's level and input as well.
3. **Check for notes arriving.** Play a key and look for a flash on the
   Pi's green LED or the dashboard's MIDI activity panel. No activity?
   Try a known working USB MIDI controller plugged directly into the Pi.
   If you only have a computer keyboard or gamepad, try the
   [built-in playing controls](quickstart.md#3-find-your-way-round).
4. **Check that no part is muted.** The start of the display's top line says so:
   `X:` is the whole output, `M:` is a TG that is muted or silent because another
   is soloed. **All TGs → Every TG Heard** ends every mute and solo of a TG.
   Turn up the volume to end a mute of the whole output.
5. **Check which part hears your notes.** In a TG's menu, check **Channel**,
   **Device**, **Volume** and **Note Limits**. Try **First Light** in
   bank 127 if it is on the card. It listens on any channel. Save the
   current setup first if you want to keep it, because loading replaces it.
6. **Separate audio from MIDI.** If you can edit the card, add
   `debug.demo = true` to the end of `minidexed.lua` and boot with no
   keyboard connected. A repeating scale confirms the audio path. A MIDI
   note stops it. Remove the setting when done. If the scale is silent,
   check **Problems** for a sound device or wiring error.

If you hear clicks or gaps under load, try fewer active parts or a lighter
[TG preset](configuring.md#tg-presets). For crackling or hum even on a single
part, try a different audio lead, input or output before changing synth
settings.

## The Pi will not start or keeps restarting

1. Check the power supply, remove nonessential USB devices, and make sure
   the card is fully inserted with the power off. Try a power supply rated
   for your model. [Raspberry Pi setup and power requirements](https://www.raspberrypi.com/documentation/computers/getting-started.html)
2. A blank display alone can be a display fault. Play a note or connect an
   HDMI screen before power-on to see whether the instrument has started.
   Repeating LED flash patterns before LuaMiniDexed loads can come from
   the Pi's firmware. [Raspberry Pi LED codes](https://www.raspberrypi.com/documentation/computers/configuration.html#led-warning-flash-codes)
3. If the Pi freezes a few seconds after starting, try removing
   `usbspeed=full` from the card's `cmdline.txt`. Keep the remaining
   options on one line. For a card that never boots, try a fresh copy
   of the [release image](quickstart.md#1-make-the-sd-card) on a spare card.
4. If the display says **safe boot**, repeated crashes have caused the
   instrument to start without user scripts. Further recovery levels can
   disable the network, HDMI or USB. Check the log for the first error.
   Undo the last change to `minidexed.lua` or move a newly added script off
   the card, then boot again. Keep a copy of the failed file and
   `minidexed.last-good.lua` for comparison.
   [Safe boot and last good settings](configuring.md#safety)

## A display or control does not work

| Symptom | What to check |
|---|---|
| Small LCD stays blank or shows blocks | Check that the settings match the display type and connection. For an I²C LCD check the address (the release uses `0x27`), the contrast and both signal wires. [Small display guide](lcd_guide.md#the-display-shows-nothing-or-nonsense) |
| HDMI picture is blank but the synth plays | Check the monitor input and cable, connect before power-on, then check `screen.enabled` and the boot mode. The screen needs a picture of 1920×1080. Press a key in case it has gone black by itself (**Screen → Blank After**). [HDMI screen](configuring.md#hdmi-screen) |
| Segment display stays blank or shows the wrong digits | Check the board type, address and display contents, including the selected display test. A segment display is usually a secondary display. [Segment display setup](segments.md#connect-one) |
| Knob moves the wrong way or does nothing | Check **Lock**, the selected board preset, and whether the settings have GPIO numbers and not physical pin numbers. If it turns the wrong way, swap its `clock` and `data` in the settings. [Wiring knobs, buttons and pedals](wiring.md#knobs-buttons-and-pedals) |
| USB MIDI device is missing or drops out | Try a direct connection with a known data cable. Connect it before booting, especially in a restricted boot mode. If several USB devices are unreliable on a Pi 4, check its bootloader using a spare card. [Raspberry Pi bootloader instructions](https://www.raspberrypi.com/documentation/computers/raspberry-pi.html#reset-the-raspberry-pi-bootloader) |

For a new build or a fault involving several pins, start with the wiring
guide. **Pinsafe** can produce a report you can read on a computer.
The **interactive walkthrough** asks you to try each device and lets you
keep a working configuration. [Choose a wiring check](wiring.md#choose-a-wiring-check)

## Sounds from a USB drive or from samples are missing

- **Nothing of the drive is there.** The drive must be FAT32 or exFAT, and the folders
  `performance`, `sysex` and the others must be at its top, not inside another
  folder. Unzip a pack first. The display says **Sounds ready** once it has found them, and
  **Performance → USB Drive** is there. The drive's performance banks begin at number 129.
  [Packs and USB drives](performances.md#share-sounds-packs-and-usb-drives)
- **A performance from the drive plays without its script.** Scripts on a drive run only
  once you allow them: **Performance → USB Drive → Scripts**, each time you plug it in.
- **New WAV files or SoundFonts are not in the menus.** Put them in `samples/` or
  `soundfonts/` on the card and restart. They are listed as the Pi starts.
- **A sample does not load.** Look in **Problems**. Samples are held in memory, which the recorder
  shares. If there is not enough, use smaller files, shorten the recorder's loop (`record.seconds`)
  or raise `record.reserve_mb`. [Sampler](../src/cores/sampler/README.md) · [Recording](configuring.md#recording)
- **A TG plays a DX7 in place of another synth.** The kernel on the card does not have that
  synth. The release's own kernels have them all. Its `dx7-kernels` ZIP has the DX7 alone.
  [Other synths](configuring.md#other-synths)

## The wrong sound plays or a save does not stick

- **Several parts answer one DAW track.** Start with a multitimbral
  performance or set each part's **Channel** and **Device** explicitly.
  A TG on **Omni** listens on every channel. [Set up parts for a DAW](performances.md#set-up-parts-for-a-daw)
- **The sound changes when you press Play or change presets on the keyboard.**
  Check for MIDI Program Change and Bank Select. On the performance select
  channel, a program change loads a whole performance. On a TG's channel,
  it chooses a voice, and the display names it; undo has the sound before. The
  performance that plays is not loaded again over changes that you have not saved. [MIDI programs and performance recall](performances.md#recall-with-midi)
- **It plays correctly but starts with a different sound next time.**
  **Save → New** puts a performance in a bank. **Save → Use at start**
  sets the sound that loads at power-on. Use both if you want both.
  [Keep a favourite or an edit](performances.md#keep-a-favourite-or-an-edit)
- **The screen says “Read-only card” or “Till power off”.** Changes made
  in memory in a locked boot mode can disappear at power-off. Use the **SD Card**
  menu, if available, or edit `boot.mode` on the card with a computer.
  [Open a locked card](configuring.md#getting-back)
- **You see a settings error after editing a file.** Check **Problems** for
  the filename and line, then inspect the file in a plain text editor. A syntax
  error can make the Pi use its last good settings. Settings written in
  `minidexed.lua` can override a board preset. [Settings file](configuring.md#the-settings-file)

## A recording is missing or interrupted

- **Silence while saving** is expected in the default saving mode.
  Wait for **Record** to show completion. Choose **Saving → Background**
  for the next take on a supported Pi if you need the sound to continue.
- **Can't find the take?** Check both the SD card and any USB drive
  you had connected. Start in `recordings/` and look under your unit
  and session folders. The **Saved** message gives the filename. While
  writing, the dashboard's **Configuration** panel shows the session
  folder and filename. Afterward, look for the recorder's **saved** line
  in the log for the full path. **Record → Next file** shows just the name,
  such as `0001`. In a read-only mode, use a writable USB drive that the
  mode allows.
- **Does the display say `No drive`?** The recorder is set to a USB drive that is not
  plugged in. Plug it in, or choose another place in **Record → Drive**. **Auto** takes a USB drive if
  there is one, else the card.
- **A save stopped or failed?** If the instrument is still on and the recorder
  is holding the take, check the free space and destination, then choose
  **Save** again before changing the mode or starting another take.
- **Only the end of a long set is there.** Loop mode keeps a rolling window.
  Choose **Start to stop** and **Background** before the next long take.
  [Recording modes and files](configuring.md#recording)

## The Pi is unreachable

- **No address shown.** With a screen, check the dashboard's Network panel
  and **Problems**. For Wi-Fi, confirm the name, password and country in
  `wpa_supplicant.conf`, and that the access point offers WPA2. For a cable,
  check that `network.type = "ethernet"`. Some boot modes and safe boots
  turn the network off. [Connect to Wi-Fi](quickstart.md#wi-fi) · [Network settings](configuring.md#network)
- **The address works but the name does not.** Use the displayed IP address
  instead of `MiniDexed.local`. Make sure the computer and Pi are on the
  same local network. FTP, telnet and OSC each have their own enable setting.
- **The browser editor plays locally but won't connect to the Pi.** The
  editor's **Pi over MIDI…** and **Live** use two-way MIDI and need SysEx
  permission in the browser. Connect both MIDI directions. Check that the
  boot mode and `lua.script_sysex` allow the transfer. A browser running on a phone
  can edit a performance locally even if its MIDI connection is unavailable.
  [Connect the editor to the Pi](patch_editor.md#to-and-from-the-pi)
- **The Live page does not connect by the network.** Set `network.web_midi = true` in
  `minidexed.lua` first: it is off as it comes. Type the Pi's name or address, as the
  page cannot search for it. If a page from the web is refused, use the page as a file on
  your computer. [Ways to connect](patch_editor.md#the-ways-to-connect)

## Read the logs and ask for help

1. Open **Problems** near the end of the top menu. Start with the first
   message. Press the menu knob (or **Enter**) while viewing Problems to write a fresh
   `minidexed.log` on the card. A read-only card cannot write that file.
   Otherwise the log on the card may be of an earlier start: look at its first line.
   - With no display, type `log save` at the
     [text console](using_lua.md#the-serial-console) if one is available.
   - With neither, put `debug.demo = true` in `minidexed.lua`. If it then plays by
     itself, the sound output works and the fault is in the input. `WIRING-REPORT.txt` on the
     card says what was found of the knobs and the display.
2. After a crash, let the Pi restart by itself before switching off.
   The next boot can write `minidexed-crash.log`. If the card is read-only,
   try `blackbox last` on the console. [Crash recovery](configuring.md#after-a-crash)
3. If you need help, include:
   - The Pi model, the LuaMiniDexed version shown at startup, and your
     audio, display and MIDI connections.
   - What you did, what you expected, what happened, and the first message
     in **Problems**. Say if it happens on a fresh card or started after a
     change.
   - `minidexed.log`, `minidexed-crash.log` or `WIRING-REPORT.txt` if present,
     and the relevant settings from `minidexed.lua`. Remove passwords
     and any other private information before sharing them.

You can use the same information when you contact your box's builder or
[open a project issue](https://github.com/johnhw/LuaMiniDexed/issues).
