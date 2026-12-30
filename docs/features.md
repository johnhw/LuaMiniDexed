# LuaMiniDexed feature map

LuaMiniDexed turns a Raspberry Pi into a playable FM instrument. Plug in a MIDI keyboard and play DX7 sounds, build a layered instrument, or use separate parts for a whole arrangement. You can set up sounds and performances from the instrument's menus or the browser editor.

- **Set up a Pi and play your first sound.** [Quick start](quickstart.md)
- **Hear and edit sounds before building anything.** [Open the browser patch editor](https://johnhw.github.io/patch_editor/index.html)
- **Choose a Pi, audio output and controls.** [What you need](quickstart.md#what-you-need)

[Sounds](#find-and-make-sounds) · [Parts and performances](#build-a-performance) · [Expression and effects](#shape-the-sound-while-you-play) · [Controls and connections](#connect-and-control-it) · [Displays and audio](#choose-displays-and-audio-outputs) · [Editor](#edit-in-a-browser) · [Recording](#record-and-play-back) · [Scripts](#extend-it-with-lua) · [Setup and recovery](#set-up-and-recover)

## How the pieces fit

A **voice** is a sound, such as an electric piano. A **tone generator** (**TG**)
is a playable part. It gives the voice a MIDI input and a place in the mix.
Save the parts and effects together as a **performance**.

```mermaid
flowchart LR
    Input["Keyboard, controller or sequencer"] --> Routing["MIDI channels, splits and layers"]
    Routing --> TGs["Tone generators<br/>One voice per part"]
    TGs --> Mix["Mix and effects"]
    Mix --> Speakers["Audio output"]
    Mix --> Recorder["Recorder"]
```

For example, one keyboard can play bass below middle C and piano plus pad above it. The bass, piano and pad each have their own TG. Save the three parts together as a performance and recall it for the next song.

## Find and make sounds

| What you want to do | What you can use |
|---|---|
| Play familiar DX7 sounds | Load individual Yamaha DX7 voices and standard `.syx` banks. Start with the sounds and Soundplantage performances on the card. [More sounds](quickstart.md#4-more-sounds) |
| Browse a collection | Search by voice name and audition sounds from banks and ZIP collections on the card. [Voice library](configuring.md#the-library) |
| Shape an FM voice | Edit the six operators, their envelopes and frequency ratios, and the algorithm that connects them. Choose the modern, Mark I or OPL DX7 engine variant. [Voice editing](configuring.md#the-menus) · [Synth settings](settings.md#engine) |
| Go beyond the original DX7 | Try TX81Z waves and frequency options, harmonics, noise, CZ-style morphs, phase distortion and waveshaping. Use DX7II/TX802-inspired pitch and key scaling options or define your own operator algorithms in Lua. Extended voice data can travel with a performance or alongside a standard bank. [Operator waves](configuring.md#operator-waves) · [Extended voices](configuring.md#beyond-the-dx7) · [Custom algorithms](using_lua.md#algorithms-of-your-own) |
| Mix different kinds of synth | A custom build can add SID, SoundFont sampling, pads made from WAV files, Retro and a pulse-wave synth. Choose the synth per TG in a build that includes it. [Other synths](configuring.md#other-synths) |

## Build a performance

| What you want to do | What you can use |
|---|---|
| Layer several sounds on one keyboard | Give several TGs the same channel. Set each part's level, pan, tuning, polyphony and effects sends. Add unison for a wider sound. [Layer or split a keyboard](performances.md#layer-or-split-one-keyboard) |
| Split the keyboard or respond to how hard you play | Set note and velocity ranges per TG. Crossfade across the split or blend sounds as velocity changes. [Soft layers](configuring.md#soft-layers) |
| Run a multitrack arrangement or share one Pi | Assign parts to different MIDI channels or input devices. Give each player a sound and keep their controls separate. [Set up parts for a DAW](performances.md#set-up-parts-for-a-daw) · [Playing together](playing_together.md#several-people-at-one-box) |
| Save, recall or reuse a setup | Save performances in banks, recall them from the menu or by MIDI program change, and use **Take TGs** to borrow parts from another performance. Lua and editor JSON performance files can hold the voices as well as the mix. [Save a performance](performances.md#keep-a-favourite-or-an-edit) |
| Prepare a set for a gig | Order performances with the set-list script and step through them with a footswitch. Use checkpoints to return to a saved state. [Set list](../examples/scripts/README.md) · [Checkpoints](using_lua.md#performances-as-tables-and-checkpoints) |

The number of TGs and notes you can play together depends on the Pi and audio settings. TG presets group the part count, polyphony, sample rate and oversampling so you can trade CPU load against sound quality. [TG presets](configuring.md#tg-presets) · [Oversampling](configuring.md#oversampling)

## Shape the sound while you play

| Area | What you can do |
|---|---|
| **Touch and tuning** | Set response curves for velocity, pressure and pedals. Use polyphonic aftertouch, portamento and pitch bend. Load Scala scales and keyboard mappings, including a different tuning for each TG. [Response curves](configuring.md#response-curves) · [Microtuning](configuring.md#microtuning) |
| **Modulation** | Route controllers, LFOs, envelopes, eight macros or another TG's loudness to supported sound and effect parameters. Move several settings from one knob. Keep a patch moving on its own or in time with the beat. [Modulation](configuring.md#modulation) |
| **Tempo** | Use an internal tempo or follow MIDI clock, send clock to other gear, and use swing. Sync LFOs, echoes and scripts to the beat. [MIDI clock and tempo](configuring.md#midi) |
| **Per-part sound** | Use resonant filters, overdrive and compression on the parts that need them. Choose filter types such as low-pass, band-pass, high-pass, notch and ladder. [TG settings](configuring.md#the-format) |
| **Shared mix** | Add chorus, stereo delay, phaser or flanger, overdrive, plate or Dattorro reverb, EQ, stereo width and master compression. Adjust sends per TG and configure the effects order. Use venue EQ to correct a room across performances. [Effects](configuring.md#effects) · [Venue EQ](configuring.md#the-venue-eq) |

## Connect and control it

```mermaid
flowchart LR
    Midi["MIDI keyboard or sequencer"] -->|"USB MIDI or DIN via a MIDI interface"| Pi["LuaMiniDexed<br/>Raspberry Pi"]
    Local["Computer keyboard or gamepad"] -->|"USB"| Pi
    Panel["Panel knobs and buttons"] -->|"GPIO"| Pi
    Computer["Computer or tablet"] <-->|"Wi-Fi or Ethernet<br/>Network MIDI, OSC or file transfer"| Pi
```

| From | What you can do |
|---|---|
| **MIDI keyboard, sequencer or DAW** | Play over USB or a wired DIN MIDI interface, or use RTP-MIDI/AppleMIDI or UDP MIDI on the network. Route or forward messages with MIDI thru. Use bank and program changes to select sounds, or SysEx to send voices and edit parameters. Export a bank and program name list for compatible DAWs. [MIDI](configuring.md#midi) · [SysEx](configuring.md#sysex) |
| **Knobs, buttons and pedals** | Assign MIDI controls with MIDI Learn, including pickup for absolute knobs and support for endless encoders. Map physical encoders, GPIO buttons and MIDI messages to menu, playing or recording actions. [Wiring and pinout](wiring.md#knobs-buttons-and-pedals) · [MIDI Learn](quickstart.md#6-use-your-knobs-midi-learn) · [Controls](configuring.md#controls) |
| **Computer keyboard or game controller** | Navigate menus, change sounds and play notes or chords. On supported USB gamepads, use sticks and triggers for expression or map them to your own actions. [Keyboard and HDMI menus](quickstart.md#the-menus-on-an-hdmi-screen) · [Game controllers](configuring.md#game-controllers) |
| **Tablet or networked computer** | Launch phrases and MIDI files on the bar from a tablet: [A set from a tablet](tablet_stage.md). Use OSC to play, read or change named parameters, or trigger actions. Wi-Fi and Ethernet can also carry FTP for files, a remote console, service discovery and remote logging. [OSC](configuring.md#osc) · [Network](configuring.md#network) |

Bluetooth LE MIDI is experimental and requires a compatible Pi and a custom build. Some Pi configurations can present a USB MIDI device to a computer. [Bluetooth MIDI](configuring.md#midi-over-bluetooth) · [USB gadget settings](settings.md#usb)

## Choose displays and audio outputs

| If you want | Options |
|---|---|
| **A compact front panel** | Use a character LCD, OLED or SPI colour display with encoders or buttons. Edit sounds and browse performances from the menus, with undo for menu edits. [Displays](configuring.md#displays) · [Menu controls](quickstart.md#3-find-your-way-round) |
| **A number or short label beside a control** | An HT16K33 segment display can show a value, name, TG number, tempo or status. Combine boards for longer text, or let a Lua script draw its own display. [Segment displays](segments.md) |
| **A full dashboard** | An HDMI monitor can show searchable menus, levels, playing notes, MIDI and OSC activity, recording status, logs and a Lua console. Change the layout or theme, or show large text and status badges on a stage monitor. [HDMI screen](configuring.md#hdmi-screen) · [Stage dashboard](hdmi_stage.md) |
| **A headless sound module** | Play and recall sounds over MIDI, or use a text terminal to read and change the current performance. [Use the console](performances.md#use-the-console-without-a-display) |
| **An audio connection to an amp, mixer or monitor** | Choose an I²S DAC, the headphone socket or HDMI audio, depending on your Pi. USB audio output is experimental. Check the model-specific options before choosing hardware. [Other sound outputs](quickstart.md#other-sound-outputs) · [USB audio](configuring.md#a-usb-audio-interface) |

![Dashboard showing the menu, audio levels, tone generators, notes, recording status and logs](images/dashboard.png)

## Edit in a browser

- **Create or audition a performance.** The patch editor runs the sound engine in the browser. Edit each TG, drag envelopes, set effects and audition with a computer keyboard, MIDI keyboard or MIDI file. Undo changes, compare edits and copy settings between parts. [Patch editor guide](patch_editor.md)
- **Work with your files.** Browse and audition SysEx banks and ZIP libraries, open performance files and export your work. Download the standalone HTML editor for offline use in Chrome or Edge. [Starting the editor](patch_editor.md#starting) · [Editor files](patch_editor.md#files)
- **Work with a Pi.** Transfer whole performances over MIDI or by file. Open the separate Live page to edit the instrument's sound while it plays. [To and from the Pi](patch_editor.md#to-and-from-the-pi) · [Live page](patch_editor.md#the-live-page)

![Patch editor showing a tone generator's operators, envelopes and performance controls](images/patch_editor.png)

## Record and play back

| What you want to do | What you can use |
|---|---|
| Record a take or save the last few minutes | Start and stop a take, or leave the recorder in loop mode and save what just happened. Record the effects mix or dry signal to WAV on the SD card or a USB drive. [Recording](configuring.md#recording) |
| Keep playing while saving | Configure background recording on supported Pi models. [Recording in the background](configuring.md#recording-in-the-background) |
| Revisit the notes and the patch | Save incoming or per-TG MIDI and a copy of the performance alongside the audio. Replay a MIDI file through the same sounds or new ones. [Recording](configuring.md#recording) · [MIDI file playback](using_lua.md#playing-a-midi-file) · [Phrases and MIDI files on the beat](using_lua.md#phrases-and-midi-files-on-the-beat) |

## Extend it with Lua

Try the included arpeggiator, chord player, chiptune arpeggios, slides and echoes, four-track MIDI phrase looper, voice morphing, mix scenes, set list, chance patterns, cues from a tablet or MPE-style expression script. [Example scripts](../examples/scripts/README.md) · [Playing together](playing_together.md)

| What you want to change | Where to start |
|---|---|
| **Notes and expression** | Filter or generate MIDI, add tempo-synced patterns, change voices during play or give each note its own expression. [Note filters](using_lua.md#note-filters) · [Lua API](lua_api.md) |
| **Controls and displays** | Add menus, actions, console commands and dashboard widgets. Drive your own buttons, sensors or displays over GPIO, I²C or SPI. [Extending the UI](using_lua.md#extending-the-ui) · [Hardware interfaces](using_lua.md#hardware-of-your-own-gpio-i2c-and-spi) |
| **How a performance behaves** | Save script settings with the performance and name the scripts it needs. Change settings on the instrument with menus, the console, MIDI or Lua. [Script settings](using_lua.md#saving-a-scripts-settings-in-the-performance) · [Live settings](configuring.md#changing-settings-while-running) |
| **How you develop a script** | Load from the SD card or MIDI SysEx, or reload over the network via FTP. Schedule a live update for the next bar and return to the previous script if the update fails. [Running Lua](using_lua.md#three-ways-to-run-code) · [Live coding](live_coding.md) |

## Set up and recover

| Situation | What helps |
|---|---|
| A new build or ready-made board | Start with a board preset, or run the wiring walkthrough to try the controls, displays, MIDI and sound step by step. Get a wiring report for issues you need to investigate. [Board presets](configuring.md#board-presets) · [Wiring](wiring.md) |
| Sounds stick, go quiet or break up | Use panic if a note is stuck. If you hear gaps or have startup trouble, open **Problems** or read the log from the card. [Troubleshooting](troubleshooting.md) |
| A stage setup with fewer moving parts | Choose read-only or a restricted boot mode. Run with the card's files in RAM if you need to reduce SD card access, and check when changes are written back. [Boot modes](configuring.md#read-only-iron-and-lockdown) · [The card in RAM](configuring.md#the-card-in-ram) |
| Moving from MiniDexed or updating this build | Keep your DX7 banks and convert older INI settings and performances. Check the notes for your release when updating. [MiniDexed migration](quickstart.md#upgrading-from-an-older-minidexed) · [Release changes](changes.md) |

This map follows the source tree. For the features in a particular release, use the documentation packaged with its download. For defaults and ranges, see the generated [settings reference](settings.md).
