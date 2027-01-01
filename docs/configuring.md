# Configuring LuaMiniDexed

Use this guide to look up a setting, change the hardware or edit a
performance file. If you are setting up the instrument for the first time,
start with the [Quick start](quickstart.md). For menu-based tasks such as
a split or a set list, see [Play and organise performances](performances.md).

| What you are changing | Where it lives |
|---|---|
| How the instrument starts and what is connected | `minidexed.lua` on the SD card. It holds board, sound, MIDI, display, network and boot settings, including the default effects. |
| What you play | The startup sound in `performance.lua`, and other performances in numbered banks under `performance/`. These hold the individual parts (TGs), their voices, mix and performance effects. |
| What you leave set between sessions | The instrument writes settings such as volume and MIDI clock source to `as-left.lua`. It also keeps MIDI Learn assignments and venue EQ in their own files. [What is kept](#what-is-kept) |

The card's Lua files are plain text. You can edit a setting by copying the
line for it below or in the [settings reference](settings.md).

**In this page**

| To | See |
|---|---|
| edit the settings | [The settings file](#the-settings-file), [board presets](#board-presets), [changing settings while running](#changing-settings-while-running). [Every setting](settings.md) has a page of its own |
| set up the sound | [Sound](#sound), [the volume](#the-volume), [a USB audio interface](#a-usb-audio-interface), [latency](#audio-latency), [how many TGs and notes](#synth-engine), [TG presets](#tg-presets), [heat](#heat-and-the-cpu-clock), [oversampling](#oversampling) |
| use other synths than the DX7 | [Other synths](#other-synths), [what moves each note](#what-moves-each-note), [the voice's parameters](#the-voices-parameters) |
| shape the whole mix | [Effects](#effects), [the venue EQ](#the-venue-eq), [microtuning](#microtuning) |
| see what it does | [Displays](#displays), [HDMI screen](#hdmi-screen), [the Pi's own LEDs](#the-pis-own-leds) |
| control it | [The menus](#the-menus), [buttons and knobs](#controls), [game controllers](#game-controllers), [MIDI learn](#midi-learn), [controller files](#controller-files) |
| connect it | [MIDI](#midi): [programs and banks](#programs-and-banks), [CCs](#what-each-cc-does), [tempo and clock](#tempo-and-midi-clock), [devices](#midi-devices), [Bluetooth](#midi-over-bluetooth). [A real DX7](#with-a-real-dx7), [network](#network), [OSC](#osc) |
| record | [Recording](#recording), [the files](#the-files), [a USB drive](#record-to-a-usb-drive), [recording in the background](#recording-in-the-background) |
| keep it running | [Problems](#problems), [safe boots](#safe-boots), [after a crash](#after-a-crash), [read-only, iron and lockdown](#read-only-iron-and-lockdown), [the card in RAM](#the-card-in-ram) |
| write performances | [Performances](#performances), [the format](#the-format), [voices as tables](#voices-as-tables), [operator waves](#operator-waves), [beyond the DX7](#beyond-the-dx7), [soft layers](#soft-layers), [response curves](#response-curves), [modulation and macros](#modulation) |
| add voices | [Voices](#voices), [the library](#the-library), [waves in a bank](#operator-waves-in-a-bank) |
| write a program that talks to it | [SysEx](#sysex), [Identity Request](#identity-request), [operator waves over SysEx](#operator-waves-over-sysex) |
| come from an older version | [Converting old `.ini` files](#converting-old-ini-files) |

Menu paths in this guide look like **Performance → Load**. Settings
you can put in a file look like `sound.device`.

## The settings file

1. Turn off the instrument when it has finished saving and put the SD card
   in your computer. Copy `minidexed.lua` somewhere safe before editing.
2. Open `minidexed.lua` in a plain text editor. Add the setting you want at
   the end. If you edit an existing example line instead, remove the initial
   `--` so the setting takes effect.
3. Save the file as plain text with its original name, eject the card,
   put it back in the Pi and restart. Check **Problems** if the change
   did not take effect.

For example, to select an I²S audio board and set a quiet starting level:

```lua
sound.device = "i2s"
sound.master_volume = 40
```

- Use straight quotes around text, numbers without quotes, and
  `true` or `false` for switches. Text after `--` is a comment.
- An omitted setting uses the board preset's value, if supplied, or the
  built-in default. A whole-section assignment such as
  `sound = { device = "i2s" }` replaces earlier assignments for that section.
  Add any per-setting overrides below it.
- An invalid value appears in **Problems**. The instrument can clamp a number
  to its permitted range, replace an invalid value with the applicable
  default, or ignore a bad entry in a control list. A syntax error can
  cause the whole file to fall back to `minidexed.last-good.lua`.
  [Recover from a settings error](troubleshooting.md#the-wrong-sound-plays-or-a-save-does-not-stick)
- You can use a Lua condition to share one file across different models.
  For example, `if platform.MultiCore then engine.tone_generators = 16 end`
  sets the part count only on multicore Pis.

**A new release card** differs from the built-in defaults in a few settings: it has
`board = "luaminidexed"`, the network on, a recorder that always keeps the last 15 minutes
(`record.mode = "loop"`, `record.seconds = 900`), a mark on the display when MIDI comes in
(`display.midi_activity`) and Knob Pickup on (`midi.learn_pickup`).
"Default" in this guide means the built-in one.

### Board presets

`board = "NAME"` applies `SD:/boards/NAME.lua` (from [`hwconfig/`](../hwconfig/) in the source): a
file of settings like this one, with only what the board fixes (sound device,
display, buttons and encoders). A setting in `minidexed.lua` replaces the board's, whatever
its value, so a board's file can be updated without losing your own changes:

```lua
board = "serdaco_mp32l"
ssd1306.height = 64             -- this one is the taller display
ssd1306.rotate = false          -- not turned, though the board's file says so
```

To take a pin or an address of the board's away, write `false`: `hd44780.i2c_address = false`. (`nil`
is as if you had not written it.)

**A settings file from lua-1.6 or before** lists every setting, most at their defaults. If you name a
board in such a file, a value that is a default, or that the old release's card had for its
own hardware, gives way to the board's, because it cannot be told from one you chose. The log names each. To
have your own values count, keep only the settings that you want in the file.

The boards there are, by the name to write:

| `board =` | The board |
|---|---|
| `"luaminidexed"` | the [wiring guide's pinout](wiring.md#pinout): the release's card has it |
| `"pirate_audio"` | Pimoroni's Pirate Audio |
| `"DT-DX"` | DTronics DT-DX |
| `"serdaco_mp32l"` | Serdaco's MP32L |
| `"chrissy-mt32-pi-midi-hat"` | Chrissy's mt32-pi MIDI hat |
| `"dxeus_machina_eurorack"`, `"genxnoise_desktop_module"` | genXnoise's Eurorack and desktop modules |
| `"diyelectromusic-RpiMiniDexedHD44780"`, `"diyelectromusic-RpiMiniDexedSSD1306"` | diyelectromusic's IO module, with an LCD or an OLED |
| `"diyelectromusic-RPi400MIDIAudio"` | its MIDI and audio module for a Pi 400 |
| `"diyelectromusic-RpiQuadDACMiniDexed"` | its board with four DACs (a Pi 5) |
| `"diyelectromusic-RpiV1MiniDexedIOBoard"` | its IO board for a Pi 1 |

To add a board, put a file of its settings in `boards/` (and send it to
[`hwconfig/`](../hwconfig/) upstream).

### TG presets

`engine.preset = "NAME"` sets how many TGs there are and how the sound is made for
them: `engine.tone_generators`, `sound.sample_rate`, `sound.chunk_size` and, for some,
`engine.polyphony` and `engine.oversampling`. Any of these that the file sets itself replaces the preset's:

```lua
engine.preset = "TG16 96kHz"
engine.polyphony = 16           -- the preset's TGs and rate, fewer notes each
```

| Preset | TGs | Sample rate | Chunk | Notes per TG |
|---|---|---|---|---|
| `"TG16 48kHz safe"` (`"super-safe"`) | 16 | 48 kHz | 512 (5.3 ms) | 32 |
| `"TG16 48kHz"` | 16 | 48 kHz | 256 (2.7 ms) | 32 |
| `"TG16 96kHz"` | 16 | 96 kHz | 256 (1.3 ms) | 32 |
| `"TG16 192kHz"` | 16 | 192 kHz | 1024 (2.7 ms) | 16 |
| `"TG32 48kHz"` (`"default"`) | 32 | 48 kHz | 256 (2.7 ms) | 32 |
| `"TG32 96kHz"` | 32 | 96 kHz | 256 (1.3 ms) | 16 |
| `"TG64 48kHz"` | 64 | 48 kHz | 256 (2.7 ms) | 24 |
| `"TG64x32 48kHz"` (`"risky"`) | 64 | 48 kHz | 256 (2.7 ms) | 32 |
| `"32x32x2x48"` | 32 | 48 kHz, TGs at 2x (96) | 256 (2.7 ms) | 32 |
| `"16x32x2x48"` | 16 | 48 kHz, TGs at 2x (96) | 256 (2.7 ms) | 32 |
| `"16x32x4x48"` | 16 | 48 kHz, TGs at 4x (192) | 256 (2.7 ms) | 32 |
| `"8x32x8x48"` | 8 | 48 kHz, TGs at 8x (384) | 256 (2.7 ms) | 32 |
| `"8x16x16x48"` | 8 | 48 kHz, TGs at 16x (768) | 256 (2.7 ms) | 16 |

The last five are [oversampled](#oversampling). Their names are TGs x notes x oversampling x kHz.
The release's card has `"16x32x2x48"` for a Pi 4, from its board (`boards/luaminidexed.lua`).

Preset names are case-insensitive. `"default"` is what a Pi 4 or 5 does when no
preset is set. Higher rates use more CPU. For a
setup that crackles under load, start with a conservative preset such as
`"TG16 48kHz safe"` on a Pi 4. A larger audio chunk gives the CPU more time,
at the cost of more latency. The HDMI and eight-channel DAC outputs use
their own chunk sizes. [Preset definitions](../src/lua/tgpresets.lua)

### Sound

Set `sound.device` to the output where your speakers or amp are connected.

| Output | Setting | What to check |
|---|---|---|
| I²S DAC | `"i2s"` | The release board preset uses this. A Pi 5 can also use an eight-channel DAC setup with eight TGs and `sound.quad_dac_8chan`. |
| Built-in headphone jack | `"pwm"` | Use this on a Pi that has the jack fitted. |
| TV or monitor speakers | `"hdmi"` | Set the TV to the correct input and turn up its volume. LuaMiniDexed has HDMI video on a Pi 5, and needs a separate audio output on that model. |
| USB interface alone | `"null"` and `sound.also_usb = true` | See the [experimental USB audio support](#a-usb-audio-interface) and its requirements. |

To use HDMI alongside the DAC or headphone jack on a supported model,
set `sound.also_hdmi = true`. If left unset, it follows `screen.enabled`
where HDMI mirroring is supported. The sound on HDMI then comes about 8 ms after
the other, as it is resampled to follow the screen's audio clock. Set `sound.channels_swapped = true`
if your audio channels are reversed.
[Sound settings and ranges](settings.md#sound)

#### The volume

**Master Volume** sets the overall output. The release starts at
`sound.master_volume = 27` out of 127 on a new card.

| What you want at power-on | What to set |
|---|---|
| Resume the volume you left, up to a limit | `sound.start_limit = 64` is the default. The limit is at least as high as your configured `sound.master_volume`. |
| Always start at the same level | Set `sound.master_volume` to that level and `sound.start_limit = 0`. |
| Allow any previous level | Set `sound.start_limit = 127`. |

A volume change is saved in `as-left.lua` after about ten seconds, once
no notes are sounding, or at once when you save a performance. A mute or volume of 0 is temporary. An edit to
`sound.master_volume` on the card overrides the previous saved level at
the next boot. Turning the volume up again records a new saved level.

#### A USB audio interface

**Experimental: it has been tried on no real interface yet,** only on made-up ones with the descriptors of real ones. If
you try it, please [say what happened](https://github.com/johnhw/LuaMiniDexed/issues), also when it works.

On a Pi 4 or 5, `sound.also_usb = true` sends the sound to a USB audio interface as well, a few ms behind the device's.
With `sound.device = "null"` as well, the USB interface is the only output. The notes never wait for the interface, and you may
plug it in and pull it out as you like. But plug it in before you play, as its set-up holds the notes for a moment.

- **It must be class-compliant:** one that needs no driver on a Mac, nor on an iPad. It plays 16, 24 or 32 bits, in stereo, on
  the interface's first two outputs. Its inputs are not used. If it has a MIDI port, that works with or without the setting.
- **It must have your `sound.sample_rate`.** 48000 is the default, and nearly every interface has it.
- **It is set to its full volume** (0 dB), unmuted. Turn down headphones that are plugged into it first; `sound.master_volume` is the synth's own.
- One interface at a time: a second is not used until the first is out and it is plugged in again.
- It is off in a safe boot, and in the lockdowns ([`boot.mode`](#read-only-iron-and-lockdown)).

An interface that cannot be used is named in the menu's Problems, with the reason. On the console, `stats` shows whether it ran dry or
transfers failed, and `usbaudio` prints all there is to know about it, with its descriptors: **please send these lines with a report.**
If it clicks, try `sound.usb_transfer = 2` (or 3): more sound waits in the USB controller, 1 ms later each. If `stats` shows
nothing wrong and it still clicks every few seconds, it is an interface that takes its timing from its inputs, which is not supported yet.

#### Audio latency

The sound is made a chunk at a time, and each chunk is played while the next is
made, so the chunk's length is a delay between a key and its sound. `sound.chunk_size`
counts the samples of every channel. The default for stereo, 256, is 128 frames: 2.7 ms
at 48 kHz.

- The size is a whole number of the engine's 64-frame blocks: a multiple of 128 for
  stereo (64 on a Pi 1), 512 for `quad_dac_8chan`, and 384 for HDMI. Any other value is rounded to
  the nearest multiple and logged as a warning. It is at most 4096.
- `chunk_size = 128` (64 frames, 1.3 ms) halves the delay. Each frame then costs 3-10%
  more, because the engine works a block at a time instead of two at a time. On a Pi
  4 it is safe up to about 32 TGs; 64 TGs come too close to the limit.
- A bigger chunk gives more room for CPU spikes, at the cost of a longer delay.
- To measure your own setup on a Pi, run, from the source, `tests/hw/load.sh -x 'sound.chunk_size = 128'
  TGS POLYPHONY`. The CPU guard (`engine.cpu_guard`) also sheds notes if chunks come
  near their time.

### Synth engine

- **`engine.tone_generators`** is how many TGs there are, and **`engine.polyphony`** how many notes each may play. A
  [TG preset](#tg-presets) (`engine.preset`) sets both, and your own value replaces the preset's. MIDI has 16 channels, so more than 16 TGs are for layers.
- **`engine.type`** is how the DX7's arithmetic is done: `"msfa"`, the modern way and the default; `"mki"`, as the first DX7 (the Mark I); or `"opl"`, as an OPL sound chip.

The rest is in [Every setting](settings.md#engine). With neither a preset nor settings of your own, it depends on the Pi:

| Pi | TGs | Notes for each TG |
|---|---|---|
| 4, 5 | 32 | 32 for up to 48 TGs; with more, 1536 shared out (56 TGs: 27, 64 TGs: 24) |
| 2, 3 | 8 | 16 for up to 8 TGs; with more, 128 shared out |
| 1 | 1 | 8 |

These are not limits. What costs CPU time is the notes that sound, not the number of TGs or the polyphony that is set.
So a Pi 3 can have 16 TGs of 8 notes, and a Pi 4 two TGs of 64, and a number that is too high shows only when that many notes play. (`stats` on the console shows
the longest audio chunk; [`tests/hw/load.sh`](../tests/hw/load.sh) measures a Pi.)

#### Heat and the CPU clock

Many TGs playing many notes keep three of the Pi's
cores busy. Above `socmaxtemp` in `cmdline.txt` the Pi drops to its lowest clock,
600 MHz, until it is 3 °C cooler, and while it is there the sound breaks up: at
600 MHz even 16 TGs of 32 notes take longer to compute than they last. The release
card's `cmdline.txt` has `fast=true socmaxtemp=78`. Keep both if you edit it:
- Without `fast=true` the Pi starts at full speed, but once it has been above
  `socmaxtemp` it stays at 600 MHz, even when it cools, until it restarts.
- Without `socmaxtemp` the limit is 60 °C, which a Pi 4 with no heatsink reaches in
  a minute of hard playing. 78 is the most it can be (the Pi's own limit is 85).

A Pi 4 with no heatsink, playing every note of 32 TGs of 24 notes for 10 minutes,
stayed below 70 °C with these settings. A heatsink is still worth fitting for a
warm room or a case, or a fan (`gpiofanpin=` in `cmdline.txt` switches one).

**The CPU guard** (`engine.cpu_guard`, on by default) plays fewer notes per TG before the sound can break up:

| When | What it does | Until |
|---|---|---|
| The Pi is within 6 °C of `socmaxtemp` | three quarters of the notes, down to a quarter at `socmaxtemp` | the Pi is 3 °C cooler |
| An audio chunk takes over 90% of its time at full speed | a quarter of the notes fewer, each time | 30 s of easy chunks; then they come back step by step |
| The Pi has slowed down all the same (a weak supply does that too) | half the notes | the CPU has been back at full speed for 5 s |

Each change is in the log, with its reason. If the supply's voltage has been too low, the guard says so once, in Problems: a weak
supply or a thin cable is behind many a slow Pi, and many a USB or SD card fault. To change the thresholds, set the constants of
[`cpuguard.lua`](../src/lua/cpuguard.lua) (`Warm`, `Busy` and others) in `modules`.

To check a Pi, run `tests/hw/load.sh -s MINUTES TGS NOTES` from the source: it plays every note for that
long and logs the temperature and the clock each minute.

### Oversampling

FM makes harmonics without end, and so does a bright wave of any synth, or a sample played high. Those above half the sample rate fold back down as tones
that are not in the chord: a dirt under high, bright notes. This is aliasing. `engine.oversampling = N` takes it away: each TG's notes, overdrive and filter
are made at N times `sound.sample_rate`, whichever synth it plays, then filtered and brought back down. N is 1 (the default), 2, 4, 8, 16 or 32.
The compressors, the mix and the effects stay at the sample rate.

```lua
engine.preset = "16x32x4x48"    -- 16 TGs of 32 notes, 4x, 48 kHz out
```

- **What it sounds like:** the same voices, cleaner at the top. Pitches, envelopes, levels
  and the feedback's harmonics are those of 1x. 2x takes away most of the aliasing, 4x
  nearly all of it; more is for the extreme (much modulation, high ratios, high notes, a
  hard overdrive).
- **The other synths:** the pad, the SID, the analogue synth and the drums are always made at 2x at least. The SID goes no higher than 4x (at 48 kHz; at
  96 no higher than 2x). The others go as high as you say.
- **What it costs:** a note costs nearly N times the CPU, so there are fewer of them. On
  a Pi 4 four of the presets (all but `"16x32x2x48"`, half of `"32x32x2x48"`) take 51 to
  67% of the time at worst (every effect on, every key struck at once, plain DX7
  voices); other waves and the TG filters take more. If you set it without a preset or
  `engine.polyphony`, each TG gets a share of the default notes.
- **The top of the band** (at 48 kHz): flat to 23 kHz, and 3 dB down at 24. What folds back
  onto 0-20 kHz is at least 95 dB down; between 20 and 24 kHz, where hardly anyone hears
  it, some still does.
- **Against a higher `sound.sample_rate`:** that takes everything up with it, the effects
  and the DAC too. Oversampling leaves the output at 48 kHz, and prepares each note once for
  every 64 frames however high N is.

### Other synths

A TG is a DX7, but it can be another synth:

<!-- synths: made by tools/generate.lua, of the line "In the lists" in each one's README -->
| Synth | What |
|---|---|
| [`dexed`](../src/cores/dexed/README.md) | the DX7's engine (Synth_Dexed), with all that was added to it |
| [`analog`](../src/cores/analog/README.md) | two oscillators and a filter for each note, as analogue synths have them, with a DX7's envelopes, and one oscillator that moves the other as its operators do |
| [`drums`](../src/cores/drums/README.md) | a drum kit on one TG: up to sixteen computed drums, each on its own keys or struck with another; or one of them over the whole keyboard |
| [`epiano`](../src/cores/epiano/README.md) | an electric piano, by a physical model of its tines and pickups (after Frodhes). A kernel with it is under the GPL version 3 only |
| [`grain`](../src/cores/grain/README.md) | clouds of grains: short pieces of a WAV file or of a computed sound, each from a place, at a pitch and to a side left to chance; slow motion, freezing, pulse trains |
| [`pad`](../src/cores/pad/README.md) | long, soft waves made from the harmonics of a WAV file or of a computed sound, as PADsynth makes them |
| [`retro`](../src/cores/retro/README.md) | what the old sound chips had in common: pulse, triangle and saw with a width, shift-register noise, coarse steps |
| [`sampler`](../src/cores/sampler/README.md) | soundfonts, SFZ and WAV files from the card, in stereo (TinySoundFont) |
| [`sid`](../src/cores/sid/README.md) | the C64's sound chip (reSID), a whole one for each note |
| [`square`](../src/cores/square/README.md) | a pulse wave with one envelope: the least that is a whole synth |
<!-- end -->

The release's card has them all. The kernels in `MiniDexed-VERSION-dx7-kernels.zip` have the DX7 alone, and one that you build has those you name ([src/cores/README.md](../src/cores/README.md)).
A kernel without the electric piano is under the GPL version 3 or later.

**Some are drafts:** the drums, the electric piano, `retro` and `square`. A later release may change how their voices sound.

**Each TG plays the synth you choose for it,** so one performance may have a DX7 bass, SID arpeggios and a pad over them:

- **In the menus** a TG has **Synth**, after Bank and Library. Those two and Edit Voice are then that synth's own.
  Turn back, and the voice you left is there with its edits, until you load another performance.
- **In a performance file** it is the TG's `synth`: `{ channel = 2, synth = "pad", core = { pad = { voice = 3 } } }`. A TG without it is a DX7.
  What is the synth's own is in `core`, under its name. A kernel without that synth plays a DX7 there, says so in Problems, and a save keeps
  what the file had.
- **Every synth but `square` has the DX7's TG filter and compressor** (`cutoff`, `resonance`, `filter`, `compressor`). They come after the TG's overdrive and volume, and work on all its notes together.
  They are the same on each synth, in the menus and for a CC, a route or a script, and a TG that you change from one synth to another keeps them.
  Both are off unless the file says otherwise (`compressor = { enabled = true }`); on a DX7 the compressor is on. If you have not turned that switch yourself, it goes to what the new synth has.
- **In a file** they are in the synth's own table: `core = { pad = { voice = 3, cutoff = 60, filter = { mode = "ladder" } } }`. The overdrive is not: it is beside `volume`, on every synth.
- **The pad, the SID, the sampler and the analogue synth have a second filter, in the voice:** each note's own, which follows its key, envelopes and routes. In the voice editor it is the Note Filter, or the SID's Chip Filter. Its names begin with `voice.`:

  | | Of the TG, all notes together | Of the voice, each note by itself |
  |---|---|---|
  | in the menus | TG menu: Cutoff, Resonance, Filter | Edit Voice: Note Filter, Chip Filter |
  | for a CC, a route, a script, OSC | `cutoff`, `resonance`, `filter.mode` | `voice.filter.cutoff`, `voice.filter.resonance` |
  | in a file | `core = { pad = { cutoff = 60 } }` | `core = { pad = { voice_data = { filter = { cutoff = 60 } } } }` |
  | cutoff | 0 to 99, as the DX7's | the synth's own range |
  | CC 71 and 74, as they come | on the DX7 | on these four |

- **Everything else is the same for each:** MIDI, channels, layers, the overdrive, pan, sends, effects, modulation, recording. Bank select and program changes reach the banks of the TG's own
  synth.
- **CCs 71 to 74 do what suits the synth,** unless you map them in `midi.cc`:

  | | CC 71 | CC 72 | CC 73 | CC 74 |
  |---|---|---|---|---|
  | `dexed` | resonance | | | cutoff |
  | `analog`, `pad` | the note filter's resonance | release | attack | the note filter's cutoff |
  | `sampler` | the note filter's resonance | release | attack | the note filter's cutoff |
  | `sid` | the chip filter's resonance | | | the chip filter's cutoff |
  | `grain` | Spray | release | attack | Position |
  | `epiano` | Bark | Release | | Tone |
  | `drums` | the TG's resonance | the decay of all | | the noise of all |
  | `retro` | the TG's resonance | | | the width of Osc 1 |

- **Files of your own:** the sampler plays [soundfonts](../src/cores/sampler/README.md#soundfonts) and [SFZ files](../src/cores/sampler/README.md#sfz-files) from `soundfonts/` on the card, and [WAV files](../src/cores/sampler/README.md#wav-files) from `samples/`. The pad and the
  granular synth make their sounds of the WAV files in `samples/`. Put them there and restart.
- **Your own voices** of these synths go into a bank called Favourites, one for each synth: **Edit Voice → Keep** puts the TG's voice, edits and all, into its first free place, and **Edit Voice → Store**
  into the place you choose there. It is bank 128 (bank select CC 0 at 0, CC 32 at 127), one step down from bank 1. It is a file on the card, `SD:/voices/pad.lua` for the pad, which you
  may edit, or copy to another Pi. A performance has its voices in itself, and needs none of this. (The DX7's are its [`.syx` banks](#voices).)
- **The console** has `synths`, which lists them and the TGs that play each, and `synths 2 pad`; a script has `synth.play_synth(2, "pad")`.
- **The patch editor** edits and plays all of them ([Other synths](patch_editor.md#other-synths)). Its [live page](patch_editor.md#the-live-page) has them
  as the Pi plays them.

#### What moves each note

The [modulation matrix](#modulation) moves the whole sound of a TG, every note alike. In a voice of most of the [other synths](#other-synths) (not `drums` and `square`) **each note has envelopes and LFOs of its own** too, in the voice editor and in the voice's file. They
are written much as the matrix's are. This is for `epiano`, `retro`, `sampler` and `sid`:

```lua
eg1 = { attack = 30, decay = 70, sustain = 20 },
lfo1 = { rate = 5.5, fade = 40 },
route1 = { source = "eg1", target = "filter.cutoff", depth = 48 },              -- a filter envelope, 4 octaves
route2 = { source = "lfo1", by = "mod_wheel", target = "fine", depth = 40 },    -- vibrato by the wheel, 40 cents
route3 = { source = "aftertouch", target = "level", depth = 6 },                -- press one key: that note is louder
```

| | |
|---|---|
| **EG 1, EG 2** | attack, decay, sustain and release, 0 to 99 |
| **LFO 1, LFO 2** | `shape` (`sine`, `triangle`, `saw`, `square`, `random`, `smooth`; *Wave* in the menus), `rate` in Hz, `fade` in (*Delay*), and `start`: `free` (each note at a place of its own), `key` (from its beginning) or `together`. With `sync` (*Beat*) a cycle keeps to the [tempo](#tempo-and-midi-clock) in place of the rate: `1/8`, `1/8d` dotted, `1/4t` a triplet's, up to `8/1`, eight bars of 4/4; `start = "together"` is then on the beat |
| **Routes:** Route 1 to 8 | a source, a second one that scales it (`by`), a target, and how far, in the target's own units |
| Sources | `eg1`, `eg2`, `lfo1`, `lfo2`, `velocity`, `key` (0 at middle C: a depth of 60 semitones follows the keys), `random` (another for each note), `mod_wheel`, `foot_control`, `breath_control`, `aftertouch` (the channel's, or that key's own) |

**The pad, the analogue synth and the granular synth have a DX7's envelopes.** Their `eg1` and `eg2` have `rate1` to `rate4` and `level1` to `level4` in place of the four above, and their `lfo1` is the DX7's LFO. Their envelopes for the level (`env`) and the pitch (`pitch_eg`) are the DX7's too, with
its numbers, so that what you know of one is so of the other. LFO 2 and the routes are as above:

```lua
env = { rate1 = 85, rate2 = 42, rate3 = 24, rate4 = 48, level1 = 97, level2 = 45, level3 = 99, level4 = 0,    -- struck, down, and up again
        breakpoint = 39, right_depth = 30, right_curve = "-lin", rate_scaling = 2, velocity_sens = 3 },
pitch_eg = { rate1 = 82, level1 = 34, level4 = 36 },                                                           -- into the note from below, and out of it
lfo1 = { wave = "sine", speed = 34, delay = 45, pitch_depth = 8, pitch_mod_sens = 3 },
```

With `level4` above 0 a note sounds on when the key is up, as on the DX7; a panic ends it.

EG 1, EG 2, LFO 2 and the other synths' LFO 1 do nothing until a route uses them. The LFOs' rates and the depths can themselves be moved by the matrix, a macro or a CC (`voice.route1.depth`).

### The voice's parameters

`synth.params` changes how a voice's parameters are offered: what the menus call them, how far knobs, menus and CCs
reach, how they step, and what a new voice (Edit Voice → Init Voice) starts with. It is read at boot.

```lua
synth.params = {
  ["op.level"] = { label = "Volume", init = 90 },   -- each operator's
  ["op.key_curve"] = { hide = true },               -- not in the menus
  ["op.coarse"] = { max = 8 },                      -- a voice with more keeps it
  algorithm = { init = 5 },
  ["lfo.speed"] = { step = 5 },
}
```

The names are those of the menus' targets, an operator's as `op.NAME`. Nothing here changes a voice that is loaded,
or what a file means. A value that is wrong is left out and shown in Problems. A name is that parameter of
every [synth](#other-synths) that has it; for one synth alone put it in a table by the synth's name: `pad = { ["filter.cutoff"] = { max = 100 } }`.

### Effects

The effects are an [overdrive](#drive), a [phaser or flanger](#phaser-and-flanger), a chorus, a [feedback delay](#delay), a [reverb](#reverb), an [EQ](#eq), the [stereo field](#stereo-field) and
a [compressor](#compressor) for the whole mix. The Effects menu has a menu for each, with every parameter.

These settings are the defaults of every performance. A
performance can override any of them (see [The format](#the-format)). Values are in real units: ms, Hz, dB, or 0-1.

```lua
reverb.type = "dattorro"        -- or "plate" (the default)
reverb.size = 0.7               -- 0-1; so are high_damp, low_damp, low_pass, diffusion
reverb.level = 1                -- 0 turns it off
reverb.dattorro.predelay = 20   -- ms

delay.level = 0.3               -- 0 turns it off
delay.time_left = 375           -- ms
delay.time_right = 500
delay.sync_left = "1/8d"        -- in time with the tempo, in place of time_left; "off": the ms
delay.sync_right = "1/4"
delay.feedback = 0.5
delay.tone = 10000              -- Hz: lower makes each echo darker

chorus.level = 0.5              -- 0 turns it off
chorus.rate = 0.6               -- Hz
chorus.depth = 2                -- ms
```

Each effect also has `enabled` (`true` by default). `false` takes it out of the signal
path without losing its other settings.

The delay is fed from each TG's delay send (`delay_send` in a performance, 50 by default;
TG menu: Delay Send). The reverb is fed from each TG's reverb send. A send's gain is
the square of its share of 99, as the master volume's is: 50 is -12 dB, 99 is full.
The levels go above 1: the
reverb's and the delay's to 4 (+12 dB), the chorus's to 2.

#### Delay

**In time with the music,** each side takes a note in place of its ms: `"1/32"`, `"1/16"`, `"1/8"`, `"1/4"`, `"1/2"`,
`"1/1"`, with `t` for a triplet's (`"1/8t"`) or `d` for a dotted one (`"1/8d"`, `"1/2d"`). In the menus it is Sync Left and
Sync Right. The tempo is the performance's, or `tempo.bpm`, or an incoming [MIDI clock](#tempo-and-midi-clock)'s. The clock's
small wobbles do not move the echoes, and a new tempo is followed within a few seconds, with a slight bend of the echoes' pitch.
A note longer than 2 s, at a slow tempo, is halved until it fits.

`delay.ping_pong = 1` bounces the echoes between left and right, and `delay.reverb_send` sends them on into the reverb.

#### Reverb

`reverb.type` is `"plate"` (the default) or `"dattorro"`, after Jon Dattorro's design. For long, ambient tails, Dattorro's has settings of its own. These are as they
come until you change them, and then add nothing:

```lua
reverb.type = "dattorro"
reverb.size = 0.95                   -- a long decay
reverb.dattorro.size = 1.5           -- a bigger space
reverb.dattorro.tank_modulation = 2  -- a slow chorus in the tail: it rings less as it grows
reverb.dattorro.low_cut = 120        -- Hz: the lows die sooner, so a long tail does not boom
reverb.dattorro.freeze = false       -- true holds the tail; what comes in is not added
```

Freeze is best switched as you play: a performance's modulation route
`{ source = "cc85", target = "dattorro.freeze", depth = 1 }` holds it while a pedal on
CC 85 is down (see [Modulation](#modulation)). A frozen tail fades very slowly (a few dB in
ten minutes) and is never louder than when it froze.

#### Drive

This is the overdrive each TG has (`overdrive` in a performance's TG), on the whole
mix: gain into a warm, tube-like saturation, with the level made up again, so it changes
the tone more than the loudness. It comes first, so the reverb, the EQ and the compressor
come after it. At 0 dB (the default) it is out of the signal path.

```lua
drive.gain = 15                 -- dB: 10 warms the loud notes, 20 is well overdriven, 40 fuzz
```

On the whole mix, the notes of every TG growl against each other, as through one guitar
amplifier; each TG's own `overdrive` keeps them apart. The reverb and the delay are fed by
the TGs' sends, before the drive, so their tails stay clean. To drive them too, take the
reverb's or the delay's output through it: a route with `{ "reverb", "reverb", "main" }`
before `{ "drive", "main", "main" }`. A change of gain glides (2 dB a block at most), and
turning it on or off fades over 5 ms, so a CC can play it.

#### Phaser and flanger

The phaser sweeps notches up and down the spectrum, after the drive. It is two effects in
one, by `phaser.type`:

- `"phaser"` (the default): `phaser.stages` allpass stages (2 to 12, an even number;
  half as many notches), swept up to three octaves either side of `phaser.freq` (Hz).
  The notches are spread out, as an analogue phaser's are: 4 stages are gentle, 12 deep.
- `"flanger"`: a short delay, swept from nearly 0 to twice `phaser.delay` (ms): a comb of
  evenly spaced notches, as a tape flanger's.

```lua
phaser.mix = 0.5                -- 0 off (the default), 0.5 the deepest notches, 1 the wet alone
phaser.type = "phaser"          -- or "flanger"
phaser.rate = 0.3               -- Hz: the sweep
phaser.depth = 0.7              -- 0-1: how far it sweeps
phaser.freq = 600               -- Hz: the phaser's sweep's middle
phaser.stages = 6               -- the phaser's
phaser.delay = 2.5              -- ms: the flanger's sweep's middle
phaser.feedback = 0.5           -- -0.9 to 0.9: deeper notches, ringing peaks
phaser.spread = 90              -- degrees the right channel's sweep is ahead of the left's
```

`feedback` sends the output back to the input: the notches deepen and the peaks
between them ring (it is scaled so that they are not much louder). Negative feedback
turns the comb over, for a flanger's hollow sound. `spread` sweeps the two channels apart,
so the notches move across the stereo field; 0 sweeps them alike. `mix` at 1 is the
wet signal alone: no notches, a vibrato from the sweep's pitch. A change of `type`
fades the sound to dry and back, so it does not click; the other settings glide. The Phaser
menu shows the settings of the type chosen (as it is when you open the menu).

#### EQ

The EQ shapes the whole mix, after the other effects. It has five bands: a low
shelf, three peaks and a high shelf. Each band has a frequency in Hz and a gain in
dB. The peaks also have a Q: higher is narrower. A band at 0 dB is off, and with
all five at 0 dB (the default) the EQ is out of the signal path.

```lua
eq.low_gain = 3                 -- dB: +3 below about 100 Hz
eq.low_freq = 100               -- Hz: where the shelf is half way
eq.mid2_gain = -4               -- dB: a dip at 1500 Hz
eq.mid2_freq = 1500
eq.mid2_q = 2
eq.high_gain = -2               -- dB: a little darker above 8 kHz
```

Gains go from -24 to 24 dB.

#### Stereo field

The stereo field of the whole mix, after the EQ, has a width and a position.
At width 1 and position 0 (the defaults) it is out of the signal path.

```lua
stereo.width = 0.6              -- 0 mono, 1 as it is, 2 twice as wide
stereo.position = -0.3          -- -1 all left, 0 as it is, 1 all right
```

`width` scales the side signal (the difference between the channels), so a
centred sound keeps its level as the field narrows; past about 1.5 the mix gets
phasey and sums badly to mono. `position` moves the whole field: moving right,
the left channel crosses into the right at constant power, so at 1 everything
is on the right and nothing is lost. A centred sound gets up to 3 dB louder at
the extremes, as with a stereo panner. Both can be moved by curves and the
modulation matrix (an LFO on `stereo.position` pans the whole mix); a change
ramps over one buffer, so it does not click.

#### Compressor

The compressor on the whole mix comes last, before `sound.master_volume`. It is
off until `compressor.enabled = true`. It has the settings each TG's own
compressor has (`compressor` in [a performance's TG](#the-format)), with the same
defaults but for a gentler threshold and ratio (-12 dBFS, 2:1):

```lua
compressor.enabled = true
compressor.threshold = -12      -- dBFS: compression starts above it
compressor.ratio = 4            -- above it, 4 dB in gives 1 dB out (1: none)
compressor.attack = 10          -- ms: how fast the gain comes down
compressor.release = 300        -- ms: how fast it goes back up
compressor.pre_gain = 0         -- dB before it: drives it harder
```

It never makes the sound louder: there is no make-up gain (turn
`sound.master_volume` up). The two channels share one gain, from their mean
level, so the stereo image does not move. The level is the mix's before
`sound.master_volume`, so a threshold means the same at any volume. Each
compressor (the master's and every TG's) has a high pass at 20 Hz before it,
so a DC offset does not count as level. It is always on.

#### The order of the effects

The order of the effects, and what feeds each one, is the *route*. The default
route is: the drive, the phaser and the chorus on the TG mix, the delay from the delay sends, the reverb from the
reverb sends, then the EQ, the stereo field and the compressor on the whole mix. `sound.effects_route` sets another, as a list
of `{ effect, from bus, to bus }`; the buses are `main`, `reverb` and `delay` (see
[using_lua.md](using_lua.md#effects)). For example, to EQ only what goes into the reverb (the dry mix is left as it is):

```lua
sound.effects_route = {
  { "chorus", "main", "main" }, { "delay", "delay", "main" },
  { "eq", "reverb", "reverb" }, { "reverb", "reverb", "main" },
}
```

If you set a route of your own in an earlier release, it has no drive and no phaser: add
`{ "drive", "main", "main" }` and `{ "phaser", "main", "main" }` to it, first, to have them.

With `sound.quad_dac_8chan` (8 outputs, one per TG), there are no effects: each TG goes
out as it is. It is a Pi 5's only, with `sound.device = "i2s"` and
`engine.tone_generators = 8` (else it is not used, with a warning).

### The venue EQ

The main menu's **Venue EQ** is an equalizer for the room you play in: a low shelf, three peaks and a high shelf, as the
effect `eq` has them. It belongs to the box, not to a performance: no performance changes it or saves it. It comes after everything else, the
recorder too, so a recording is made without it. The Pi keeps it (`SD:/venue-eq.lua`) and starts with it. *On* switches it
off and on to compare. With every gain at 0 dB it is out of the way and costs nothing.

Cut rather than boost: the output is already near full scale, and a boost may clip. A knob can move it, through MIDI learn or
`midi.cc[20] = "venue_eq.low_gain"`; a performance's modulation cannot. Scripts have `venue.get`, `venue.set` and `venue.flat`
(`require "venue"`).

### Microtuning

```lua
tuning.scale = "SD:/tuning/werckmeister3.scl"   -- a Scala file
tuning.keymap = "SD:/tuning/mykeys.kbm"         -- optional
tuning.offset = 0                                -- cents, every TG (a MIDI System Reset goes back to these)
```

These are for every TG, and change only the new notes of a DX7: those that sound keep their pitch.

**A TG can have a scale of its own,** saved with the performance: **Scale** in its menu offers the `.scl` files in the card's folder `tuning/`. In
the performance's file it is `tuning = "harry7.scl"`, or `"harry7.scl, keys.kbm"` with a keyboard mapping. `"equal"` is equal temperament, and empty is as the settings have it.
The notes that sound go to the new pitch as you turn Scale.

With no mapping the scale's 1/1 is on middle C (key 60), and key 69 is 440 Hz.
A file that is not there, or has a mistake in it, does not play: the display says *Bad scale*, Problems says why, and the settings' scale plays.
[Several tunings at once, step by step](playing_together.md#a-tuning-for-each-part)

### Displays

`display.type` picks the main display (there is none by default, but for what your [board](#board-presets) has). The section of
that type holds its own settings:

```lua
-- HD44780 16x2 LCD on GPIO pins (4, 17, 22-25 unless hd44780 says others)
display.type = "hd44780"

-- ... or with an I2C backpack
display.type = "hd44780"
hd44780.i2c_address = 0x27

-- SSD1306 OLED (I2C address 0x3C unless ssd1306.i2c_address says another)
display.type = "ssd1306"
ssd1306.height = 64
ssd1306.controller = "sh1106"   -- if it has that one (many 1.3 inch ones do); else leave this out

-- ST7789 colour screen (on SPI bus 0 unless spi.bus says another)
display.type = "st7789"
st7789.data = 9
```

To try one out, change these while MiniDexed runs (`set display.type "ssd1306"`, then `set ssd1306.rotate true`, on the console: [Changing settings while running](#changing-settings-while-running)): the display starts again each time. Put what works in the settings file. An I2C display that does not answer at its address is in the Problems menu, and on the console.

An ST7789 on SPI bus 0 takes pins 7, 8, 10 and 11, and `st7789.data` its own: the default
menu encoder (clock 10, data 9, switch 11) then has no pins, and is left out with a
warning. Move it (`controls.encoders`) to free pins, such as those of the board you use.

The controls, the MIDI LED, the fault LED and the reset button give way to a display on
their pins (a warning says so), and come back when it goes. While MiniDexed runs, a
display is not opened on the pin of the reset button or the fault LED as they were at
boot (put both in the settings file and restart), nor on the I2S DAC's: that would end
the sound.

A display on I2C that lost its power, or part of what it was sent (a loose lead), is
started again within about two seconds of answering. A full reset starts any display
again.

The size in characters follows from the display: 16x2 for an HD44780, 20x2
(20x4 at 64 pixels high) for a 128-pixel SSD1306, 15x2 for a 240-pixel ST7789.
`display.columns` and `display.rows` change it (a 20x4 HD44780, say), up to what the
display has: 40x4 on an HD44780, the size above on an SSD1306. With one row, only the
second of the menus' two lines shows: the value.

**The welcome text,** `display.welcome`, is shown at power on and after a full reset, each line centred, also in the HDMI screen's menu panel. It stays
until the first knob turn, button press or PC key, or until a performance is loaded over MIDI or by a button.

- A first turn or press that is for the menus, or a PC key, only clears it, as you could not see what it did. The volume, mute, a panic or any other
  [action](#controls) is done as well.
- A text of one line gets the Pi's IP address under it once the network is up. One of two lines (with a `\n`) has no address.
- A problem found at boot (the "N problems" message) replaces it.
- If it is changed while running, it applies at the next boot.

```lua
display.welcome = "LuaMiniDexed"        -- the default (the IP address under it)
display.welcome = "Stage left\nPiano"   -- \n starts a new line
display.welcome = ""                    -- none: the menus straight away
```

`display.midi_activity = true` flashes a mark in the corner when MIDI comes in.

**LED digits** can show the tempo and other values beside any main display. A four-digit HT16K33 at
0x70 needs just `display.segments = { {} }`. [Segment displays](segments.md)

A value changed from outside is shown for a moment, then the screen goes back to what
it was: a voice parameter an editor changes over SysEx (`display.show_midi_edits`), and
a value a CC moves through the CC map or MIDI learn, such as `TG1 Cutoff 64` or
`Reverb Size 0.70` (`display.show_cc_edits`). Both are on by default; neither shows a
value already on the screen, or the playing controls (the mod wheel, the pedals,
expression, pitch bend).

### HDMI screen

The HDMI screen shows a **dashboard**: the meters, the menus, a table of the TGs, a keyboard and the log. It is drawn in the background and never
holds up the sound or MIDI. It is text, 192 columns by 60 rows, and needs a picture of 1920x1080: with any other there is no screen.

| To | See |
|---|---|
| read what it shows | [the default dashboard](#the-default-dashboard), [the log's pages](#paging-the-log), [the Lua console](#the-lua-console-on-the-screen) |
| change how it looks | the menu **Screen**, [blanking](#blanking), [margins](#margins-and-a-screen-that-stays-off), [colour themes](#colour-themes), [the splash picture](#the-splash-picture) |
| use large letters for the stage | [the stage dashboard](hdmi_stage.md), and fonts of your own in `SD:/fonts` |
| build a screen of your own | [which dashboard is loaded](#which-dashboard-is-loaded), [panels](#panels), [panes](#panes), [pictures](#pictures) |

```lua
screen.enabled = true      -- false: no framebuffer at all (from the next boot)
screen.fps = 30            -- frames a second
screen.budget_us = 4000    -- the most a frame may spend drawing; the rest waits
screen.margin_x = 4        -- columns kept clear at the left and right
screen.margin_y = 2        -- rows kept clear at the top and bottom
screen.splash = ""         -- a picture shown at power on, "SD:/pictures/logo.lua" say ("": none)
screen.splash_white_ms = 0     -- how long the screen stays white before the fade
screen.splash_fade_ms = 1000   -- how long it takes to fade in from white
screen.splash_ease = 2     -- the fade's curve: 1 even, 2 or 3 slow at first
screen.splash_ms = 500     -- how long it is held after the fade
screen.splash_row = 8      -- how far down it starts
screen.dashboard = "hdmilayout"   -- the script that lays the screen out ("": none)
screen.theme = ""          -- the panels' colours: plain, midnight, neon or ember ("": the default, ember)
screen.blank_after_ms = 0  -- black after this long with no input (0: never)
```

**In the menus,** Screen has the dashboard, the theme, the blanking and the margins, from the front panel's display too. What
you set there is kept for the next start.

- **Dashboard** offers the card's scripts whose names begin with `hdmi`, and the one in use. *Standard* is `hdmilayout`, *Stage* is the [stage dashboard](hdmi_stage.md), and
  *None* is the plain log.
- If the box has no display of its own, a dashboard that shows no menus stays only until power off, so that you
  cannot lose the menus for good. ↓ (or Ctrl+Z) takes you back to the one before.
- Margins that the dashboard has no room for are not taken.

#### The default dashboard

[`hdmilayout.lua`](../examples/scripts/hdmilayout.lua) fills the whole screen with panels: the audio, the OSC and MIDI messages, the synth, the menu, stats, network and
configuration, the Lua console, a keyboard and the log.

- **Synth** shows the performance's name, the tempo, the TGs in use (those with a MIDI channel) of all
  (`TGs 13/64`), and a table of the TGs: each one's MIDI channel, voice, volume, pan and
  the notes it sounds. A TG that sounds no notes is greyed, and one that is muted or soloed has M or S. More TGs than fit are shown a page at a time, with the rows shown at the
  right of the headings (`21-30/64`); Ctrl+Page Up and Ctrl+Page Down page them.
- **Stats** has a heart that flashes on each beat: in time with the music
  while the transport runs, and at the tempo set while it is stopped, so it also shows
  that the screen is alive. Below it are the voices sounding, the TGs'
  [oversampling](#oversampling) (`Over`: `4x`), the temperature, the CPU clock and the C heap left.
- **CPU,** in Stats, is the longest audio chunk of the last second, as a share of a chunk's time. It is blank while
  `engine.cpu_guard` is off.
- **Missed audio buffers,** in Stats, counts the chunks that came too late, so that silence was played in their place. It turns
  red if it is ever above 0. (In QEMU it climbs quickly: the emulator does not keep up
  with the audio in real time.)

The Stats and Network panels' squares are orange for what is there and green while it is in
use. For the devices: an encoder as it turns or is pressed (it is there once it has been
used), a USB MIDI device's messages, the PC keyboard's keys, a game controller's buttons and
sticks, a USB drive while a recording is written to it. (The display and the DAC cannot say:
orange if they answer on I2C.) For the services: Telnet, FTP and RTP-MIDI are orange when on
and green while someone is connected, OSC green as messages come.

The last rows of the Audio panel are the [recorder](#recording)'s: a square, red while it
records; the mode (`Once`, or `Loop ∞`); how much it holds of the most it can (`3:25/10:00`,
or `last 10:00` once a loop is going round and the oldest is being let go); and a bar that
says and shows what it is doing: `ready`, `recording`, `memory full`, `not saved`,
`preparing 30%` (room made for the file), `SAVING 45%` (the bar is then the save's) or
`saved`. The Configuration panel has the file: the
next one, or the one being saved.

#### Which dashboard is loaded

With a screen, the boot loads a **dashboard**: the script `screen.dashboard` names, from
`SD:/lua/library/` (else `SD:/lua/scripts/`), which lays the screen out. The default,
`hdmilayout`, is [described above](#the-default-dashboard) (the release card has it in
`SD:/lua/library/`). `screen.dashboard = ""` leaves the plain log screen (the layout of
`screen.panes`). Changed while running, the old dashboard is unloaded and the new one
loaded; a full reset loads it again. A name that is not on the card, or a script that
fails (its panels too many for the screen, say), is shown in the menu's Problems, and
the screen stays plain. Without a screen, or in safe mode, none is loaded; nor when a
script in `SD:/lua/scripts/` has already laid the screen out itself (an older card's own
layout is kept: the log says so). A dashboard in `SD:/lua/scripts/` is loaded at boot
anyway (as every script there), and `""` does not unload it.

#### Blanking

A TV on stage, or an OLED panel, can burn in a picture that stays for
hours. `screen.blank_after_ms` turns the screen black after that long with no input:
`screen.blank_after_ms = 10 * 60000` is ten minutes (the settings file is Lua, so the
sum works). It is 0, never, by default, so that a screen gone black is never mistaken
for a fault. Input shows it again, and does what it always does as well (a note played
sounds, a key or button does its action): the buttons and encoders, a PC key, MIDI from
any device (but its clock and active sensing) and any menu event. The actions
`screen_off`, `screen_on` and `screen` (one, then the other: a button's toggle) blank it
at once and bring it back; after `screen_off`, input in the next second does not show it
again (the release of the key or button that blanked it). While it is black nothing is
drawn and nothing is sent to the screen, but the log goes on, and everything is there
again at once when it comes back.

#### Paging the log

Shift+Page Up and Shift+Page Down on a PC keyboard page the system
log back and forward, a screen at a time (Page Up and Down alone still change program),
and Shift+End goes back to the newest lines; so does a page left alone for 30 s
(`screenui.HoldMs`). The rows paged back show above the log, at the right of its
frame's top line. The log paged is the first log pane that shows every source's lines:
the plain screen's, or a panels layout's log with a level ([`hdmilayout.lua`](../examples/scripts/hdmilayout.lua)'s System
log); `screenui.LogPane` names another (`modules = { screenui = { LogPane = "syslog.log"
} }`: a panel's log pane is named after the panel, then `.log`). With no log shown the
keys do what they do without Shift (Page Up and Down change program); Ctrl+Page Up and
Down with no table shown do nothing. In the menus' list to choose from, a number being typed
or a name, the keys are the menus' (Shift+End goes to the end there). The actions
`log_page_up`, `log_page_down` and `log_follow` do the same from a button, an encoder or
a MIDI button. While the Lua console has the keys (F12), Page Up and Down page its output
instead.

#### The Lua console on the screen

The default dashboard has a Lua console: a log with
an input line under it. **F12** on a PC keyboard gives it the keys, which then play no
notes and work no menus. F12 again, or Esc on an empty line, gives them back. (In a layout of your own it is the widget `P.console()`, the last of its [panel](#panels).) A line runs on
Enter: an expression's value is shown, an error in red, and `print` (and
Lua's log lines) shows there while the console is on the screen. A loaded module is
known by its name (`synth.tg_count()`); a line such as `function f()` waits for the
rest (`>>`); a line starting with `:` is a console command (`:help`). The keys: left
and right, Home and End, Ctrl+left and right by word, Backspace and Delete, Ctrl+A, E,
K, U and W as in a shell, up and down for earlier lines, Page Up and Down for the
output.

**Tab** completes the name before the cursor: a module, its functions and fields
(`synth.note_o`), and in a string the names the function takes: a TG's settings in
`synth.set(1, "`, addresses in `send_osc("/tg1/`, settings in `config.set("`, and the
choices of one that has them. Where there are several, Tab again lists them; after a
function's bracket it shows its parameters (`synth.set(tg, path, v)`). Upper and lower
case are the same to it.

**F11** goes to a Lua console over the whole screen, inside one frame, and F11 again back
to the dashboard (the frame's title says so). It is a console of its own, with its own
lines, history and output, which it keeps while the dashboard is shown. No log lines are
shown in it: only what you type, its results, and what your lines print. It has the keys
as long as it is shown, so the keyboard plays no notes; MIDI, knobs and buttons work as
always. It needs no console in the layout.

Both consoles know two functions for playing the synth by hand
([Using Lua](using_lua.md#midi-and-osc-to-the-synth-in-a-line)):

```lua
send_midi{note_on=64, length=500}
send_osc("/tg1/cutoff", 70)
```

#### Margins, and a screen that stays off

A TV may cut off the edges of the picture (overscan), so the default layout and panels
keep a margin clear: 4 columns (40 pixels) at each side and 2 rows (36 pixels) at the
top and bottom, about 2-3% of the picture. A monitor that shows it all can take 0. Panes
given in `screen.panes` are placed where they say, margins or not
(`screen.area()` gives the part within them).

With no monitor plugged in the Pi gives no framebuffer and the screen stays off;
`hdmi_force_hotplug=1` in `config.txt` gives one anyway. `screen.fps`,
`screen.budget_us`, the margins and `screen.panes` apply at once when changed.

#### Colour themes

To change the look, choose a theme under **Screen → Theme**, or set `screen.theme`. The rest of this part is for those who make themes.

The colours are kept apart from the layout, in [`lua/themes.lua`](../src/lua/themes.lua):
`plain` (grey), `midnight` (navy), `neon` (purple, pink and cyan) and `ember` (charcoal,
amber and teal, the default: `themes.Default`). The setting `screen.theme` names the one
the dashboard and every other layout of panels use (`""`: the default; a name that is no
theme's is a problem, which lists those there are, and gives the default). From a
script, `P.set_theme("neon")` puts another over it, and `P.set_theme(nil)` takes the
script's away. Either way a layout already shown is drawn again in the new colours:
every panel's (background, text, labels, frames, the error colour), the menu's, the
keyboard's and the meters'. A script's theme goes with it, and the one set before is
back. A panel is coloured by its **role**: a layout gives each panel one (`{ name =
"midi", role = "messages", ... }`) and a theme colours roles (`roles = { messages = {
accent = 80 } }`; `accent`: the frame and title), so a theme suits any layout. The roles
the themes colour: `audio`, `messages`, `console`, `title`, `menu`, `status`, `synth`,
`network`, `settings` and `log`. A theme's `panels = { name = ... }` is only for one
layout's own panels; a panel's own colours in the layout win over the theme's. Colours a
layout's widgets ask for by name come from the theme's `names` (`P.named("title",
default)`). `P.theme()` gives the name of the one in use. A theme can define colours of
its own by RGB. To make a theme, edit one there or add one
(`require("themes").mine = { ... }` in a script, then `screen.theme = "mine"`, or
`P.set_theme("mine")` in the script). To make a dashboard of your own, copy it to
`SD:/lua/library/mine.lua`, set `screen.dashboard = "mine"`, and change its `Layout` to
rearrange it: the keyboard and the title have sizes, the other panels share the screen
by weight, so it fits any screen size and margins.

#### The splash picture

With `screen.splash = "SD:/pictures/logo.lua"` (the logo, on the release's card) or a picture
of your own, the screen shows it by itself at power on, centred across the screen, fading in
from pure white. There is none by default, as the synth waits for it. Many monitors take a few seconds to show a picture after the
Pi starts sending one, and can miss the splash: `splash_white_ms` holds the screen white
for that long first (5000 is plenty for most), and delays the sound by as much. The fade eases in: after a fraction t of `splash_fade_ms`,
the picture has t to the power `splash_ease` of its own colour. The picture is then held
for `splash_ms`. The boot waits for the splash, and the sound starts only after it,
so the synth is ready about 1.5 s later than without one. A full reset does not show it
again.

#### Panes

`screen.panes` splits the screen into panes, up to 16. A script's layout
(`screen.layout(panes)`, or panels) lies over it, and over the dashboard: when the script
goes, what was there before it is back. `screen.layout()` puts the setting's back. A **log pane** shows the log's
lines, scrolling by itself; it can take only some sources and severities. A **text
pane** shows what scripts write into it. Places and sizes are in cells, counted from 0.
Panes may have a frame and a title; neighbouring frames may share a line, and where
lines meet they join (`╦`, `╟`, `┼`).

```lua
screen.panes = {
  { name = "log", x = 0, y = 0, w = 120, h = 60, border = "double", title = "Log" },
  { name = "lua", x = 119, y = 0, w = 73, h = 24, border = "double", title = "Lua",
    source = "lua", align = "right" },
  { name = "status", kind = "text", x = 119, y = 23, w = 73, h = 37, border = "single",
    title = "Status", fg = "bright_white", bg = "blue" },
}
```

| Field | Meaning |
|---|---|
| `name` | its name, for scripts (`screen.pane("status")`) |
| `kind` | `"log"` (default) or `"text"` |
| `x`, `y`, `w`, `h` | its place and size; with a frame, the frame's outside |
| `fg`, `bg` | its colours, default white on black |
| `level` | a log pane's severities: `"error"`, `"warning"`, `"notice"`, `"debug"` (default: all), or `"none"` (only what scripts print to it) |
| `source` | a log pane's sources only: `"lua"`, or a list `{ "lua", "midi" }` (default: all) |
| `wrap` | `false`: a log pane cuts long lines (default: they wrap) |
| `source_width` | a log pane's column for each line's source (its `: ` in it; longer cut), so the text lines up; wrapped rows start under the text. `0`: the source as long as it is (default 12) |
| `border` | `"single"`, `"double"` or `"none"` (default) |
| `border_fg`, `border_bg` | the frame's colours |
| `title`, `title_fg`, `align` | the title on the frame's top line, its colour, `"left"` (default), `"centre"` or `"right"` |

The colours are `black`, `red`, `green`, `yellow`, `blue`, `magenta`, `cyan`, `white`,
the same with `bright_` in front, and `grey` (`dim`), or a number 0-255: after the 16
named, xterm's 256-colour set (16-231 a 6×6×6 cube, 232-255 greys). A script can give a
colour of its own by its RGB, which keeps a design's exact colours:
`screen.define("panel", 0x1A1A1A)`, then `bg = "panel"` (`screen.undefine("panel")`
gives its place back; the built-in names cannot be redefined). Panes' contents
may not overlap. A layout that cannot be used is logged and the old one stays.
Without `screen.panes` the screen is one log pane.

Scripts write to the screen through [`screen.lua`](../src/lua/screen.lua) (its header lists the calls):

```lua
local screen = require "screen"
local status = screen.pane("status")
status:field(0, "Volume", 100)                        -- "Volume 100", padded to the width
status:put(0, 2, { "Mode ", "dim", "Play", "bright_green" })   -- runs of colours
status:bar(0, 3, 20, 0.75, "yellow")                  -- a bar, in half cells
screen.pane("lua"):print("a line of my own")
screen.box(10, 5, 30, 8, { style = "double", title = "Box" })  -- on the background
```

Text is UTF-8: every character of the PC's code page 437 (`┌─┐`, `═║`, `█▓▒░`, `é`, `→`,
`♪`) shows as itself, and any other as `?`. Writing what a cell already shows costs
nothing, so a status pane can be written in full several times a second. A script draws
what it keeps on the background in the hook `screen.layout`, which runs after each
layout. [`examples/scripts/hdmistatus.lua`](../examples/scripts/hdmistatus.lua) is a status pane of the performance and the TGs.

A full reset (the reset button, the reset SysEx, or Lua stopping) puts the screen back
as the settings have it, before the scripts start again: the layout of `screen.panes`,
the usual colours (`screen.reset()` does the same). If Lua cannot start at all, the
log fills the screen within the default margins, so its errors show.

#### Pictures

ANSI art (`.ans` files, as drawn for DOS) is converted on a PC by
[`tools/ansi2lua.py`](../tools/ansi2lua.py), into a Lua file of cells for the card (`SD:/pictures/` holds three:
a banner, the boot's logo and the layout's title); a script draws it with
`screen.blit(pane, x, y, screen.picture(path))`, cut at the pane's edges. The converter reads the colours, cursor moves and the SAUCE record
(the width, iCE colours); `--utf8` reads art saved from a modern terminal.

```sh
tools/ansi2lua.py art.ans          # writes art.lua: copy it to SD:/pictures/
```

To show one over the whole screen later, a
script calls `screen.splash(picture, ms, row)`: it is held for `ms`
without a fade, and everything carries on behind it. ([`examples/pictures/`](../examples/pictures/) has the three, and how they were made.)

#### Panels

[`lua/panels.lua`](../src/lua/panels.lua) lays the screen out as framed panels of widgets, from a
tree that fills the screen whatever its size: `{ cols = { ... } }` and
`{ rows = { ... } }` split it, each part of a fixed `size` (cells) or a `weight` of what
is left. Each panel has its own whole frame: neighbours sit side by side, sharing no
line. The tree fills the screen within its margins (`screen.margin_x`, `margin_y`: 4
columns and 2 rows by default, for a TV that does not show the picture's edges), and is
laid out again if they change. A panel's widgets go down it, within
the size it is given, and a log takes the rows left over:

```lua
local P = require "panels"
P.show { rows = {
  { cols = {
    { size = 30, name = "audio", title = "Audio", widgets = {
      P.vu("L", P.output(1)),                            -- the output's left channel
      P.vu("R", P.output(2)),
      P.bar("Master volume", function() return volume end),
      P.indicators({ { "Reverb", function() return reverb_on end } }),
    } },
    { name = "midi", title = "MIDI", widgets = { P.log { heading = "Event Ch Val" } } },
    { name = "stats", title = "Stats", widgets = {
      P.value("CPU", cpu_percent, { format = "%d%%", every = 500,
                                    colours = { { 70, "green" }, { 85, "yellow" }, { 100, "red" } } }),
    } },
  } },
  { size = 14, name = "log", title = "System log", align = "left",
    widgets = { P.log { level = "debug" } } },
} }
P.get("midi"):print("NtOn  1  C#4  67", "green")
```

The widgets are `label`, `gap`, `value` (a colour table, a rate), `indicators`
(a label and a square, or the character `char` names, `"♥"` say, lit by a true
value or, for a moment, by a count that changes), `channels` (16 of them), `vu` (a meter in dB: it rises at once, falls 20 dB
a second and holds its peak for a second, all adjustable), `bar` (the value
shown over it), `table` (a row for each of a count, in columns: below), `keys` (a
keyboard), `picture` (one from `SD:/pictures/`, its colours
mapped to others to tint it: `recolour`; `P.picture` gives nil and why for a file that
is not a picture), `scroller` (a picture scrolled in an area of its own: below), `row` (widgets side by side), `menu`, `console`
and `log`. Each calls its function at its own rate (`every`, in ms), and draws only what
changed. Times are in milliseconds (`every`, `hold`; the menu's `refresh`). A widget's
options are checked as it is made: an option it does not know, or a value of the wrong
kind, is refused with an error that names it; a number out of range is clamped. A widget
goes in one place in a layout (the same one twice is refused).

**A scroller** shows a picture taller than its place, ANSI art say, a row of cells at a
time:

```lua
P.scroller("SD:/pictures/art.lua", { rows = 12, speed = 6, loop = true, gap = 12, pause = 1000 })
```

`rows` is how many it shows, whatever the picture's height, and `speed` the rows it moves a
second (4 if not given; below 0 it scrolls down). `loop` is `true` for round and round
(the default), `"bounce"` for to the end and back, or `false` for once through. `gap` is the
blank rows between the last and the first again: as many as `rows`, and the picture comes in from
nothing. `pause` is how long it stands still, in ms, at the start and each time it comes
to an end. `align` and `recolour` are as `picture`'s.

A source that fails shows `err` in the panel's error colour, and is reported in the
menu's Problems. A widget whose drawing fails, or whose update is slow (over
`panels.SlowMs`, 20 ms, `fault.SlowTimes` times in a row: the main loop runs it, so MIDI
waits), is stopped and reported in Problems, and its panel's title says `(stopped)`; the other widgets go
on, and its script stays loaded. One that was slow is tried again after 5 seconds (`panels.RetryMs`), then after 10, 20, up to
60, and goes on once it is quick enough; one that failed waits for the next layout.

A text too long for its place ends in `»` where it has 8 columns or more.

`P.keys()` is a keyboard of the 88 keys (`first`, `last`: others), drawn as a piano over
`rows` rows (2 by default; a white key takes 2 columns or more, so 104 columns at the
least, or the keys go in one row, a column each). Each key shows what its note is doing
in the TGs, in three colours of the theme's: its key is down (yellow in the default theme), a pedal holds
it (teal), or it sounds after its key came up (orange), dimming as it dies. It shows every TG's notes, or
`P.keys { channel = 1 }` those on a MIDI channel, `P.keys { tgs = { 1, 2 } }` those of
some TGs, or `source = fn` notes from elsewhere.

`P.table(columns, { count = n })` is a table: a row for each of `count` (a number, or a
function giving it), each column `{ heading = "Vol", fn = function(i) ... end, width = 3,
align = "right", format = ..., colours = ... }` giving row `i`'s value, formatted and
coloured as a `value`'s. A column with no width shares what the others leave. It takes
the rows left in its panel (or `lines = n`); more rows than fit are shown a page at a
time. `P.page(1)` pages the tables
shown that have more rows than fit on (`P.page(-1)` back, round from either end;
`P.page(1, "synth")` only those of a panel),
and so do the actions `table_page_down` and `table_page_up` (their amount: whole pages),
which Ctrl+Page Down and Ctrl+Page Up run on a PC keyboard. A table pages only by hand
unless `page = ms` is given (the next page every so many ms); then a table paged by hand stays there for `hold` ms
(30000) before it pages by itself again. `row_fg = fn(i)` gives every cell of row i a
colour (nil: each its own). `range = "%d-%d/%d"` shows the rows up (the first, the
last, of all) at the right of the headings' row while there are more than fit (a table
with a range needs headings). A cell is drawn only when its value changes (so a `format`
depends on the value alone), and only the rows shown are read, so a table of 64 rows
read four times a second (`every`, 250 ms) costs little.

`P.menu()` (the last widget of its panel: it takes the rows left) shows the menus as an
outline: the items opened to get there, then the list in full, with each value's
widget under its name (`P.menu { inline = true }`: beside it). A range is a bar with its
number, a few choices are shown in a row with the chosen one reversed, a switch is a
square lit when on. A name in yellow has a value that is not its default. It is the
same menu as the LCD's: whatever moves one (the encoder, the keys, MIDI, a script's
`menu.go`) moves the other, at the next frame. Frames, titles and fixed labels go on the
background, so a panel takes a pane only for widgets that change and for its log (16
panes at most). The comments at the top of [`lua/panels/widgets.lua`](../src/lua/panels/widgets.lua) list every option.

`P.widget` is a widget of your own. `draw(s)` is called as the layout is shown, and `update(s, ms)` every `every` ms after it
(80 if not given); either may be left out. `s:put(col, row, text, fg, bg)` writes in its place, from 0, and nothing of it goes
outside: `s.width` columns and `rows` rows. Without colours it has the panel's, which are in `s` too (`s.on`, `s.off`, `s.label`).

```lua
local P = require "panels"
local tempo = require "tempo"

-- The beats of a bar as four squares, the one that plays lit
local function beats()
  local last
  return P.widget {
    name = "beats", rows = 1, every = 30,
    draw = function(s) last = nil s:put(5, 0, "beats", s.label) end,
    update = function(s)
      local beat = math.floor(tempo.beat()) % 4
      if beat == last then return end           -- (draw only what has changed)
      last = beat
      for i = 0, 3 do s:put(i, 0, "♦", i == beat and s.on or s.off) end
    end,
  }
end

P.show { name = "tempo", title = "Tempo", widgets = { beats() } }
```

**Switching a panel off.** `P.set_enabled("midi", false)` switches a panel off by its
name, and `P.set_enabled("midi", true)` switches it back on. A panel that is off keeps
its frame, with "(off)" after its title, and is blank inside. It has no panes and no
widgets, so nothing of it is drawn or updated, and prints to its log are dropped. The
screen is laid out again at once: log panes show the log's lines again, and lines a
script printed to a panel (the MIDI and OSC messages) are back with it. A panel stays off in
later layouts too, until switched back on or the script that switched it off goes (if
several did, once all have).
`P.enabled(name)` tells whether a panel is on. From the console: `lua
require("panels").set_enabled("osc", false)`. A layout's own hooks can check `P.enabled`
too: [`hdmilayout.lua`](../examples/scripts/hdmilayout.lua)'s MIDI and OSC hooks do no work for a panel that is off.

The panels belong to the script that shows them: when it is unloaded, they go with it,
and the layout before them comes back (`screen.panes`', if there was none). The script need not clean up.

### The menus

The front panel and HDMI screen offer the same menu items, with different
navigation controls. Use [the Quick start](quickstart.md#3-find-your-way-round)
to learn the buttons and keys, or [Performance workflows](performances.md)
to follow a complete task.

| In the top menu | |
|---|---|
| **Performance** | Load; [Macros](#macros); Save (Overwrite, New, Use at start, Export JSON); Delete; Bank; PC Channel, the channel whose program changes pick performances (PCCH in MiniDexed); Echoes Go On, whether the echoes and the reverb ring on [into the next performance](#when-a-performance-loads) (`performance.tails`); Scripts, those of the card's `lua/library`: Off, On (this performance has it: saved with it) or Always (there whatever performance plays, from now on: `lua.always_load`), and *At start* for one in `lua/scripts`, which every start loads; Randomize, a random voice on every TG; [Take TGs](#where-they-live); USB Drive, while one with [sounds on it](performances.md#share-sounds-packs-and-usb-drives) is plugged in; Add to Setlist, while the script `setlist` [is on](performances.md#prepare-for-the-stage-or-classroom) |
| **Tone** | the menu for each TG. When groups such as **TG1-8** appear, open the group first. |
| **Effects** | A menu for each effect: every parameter ([Effects](#effects)) |
| **Master Volume** | the whole output. The next start has it as you left it, but no louder than a limit ([The volume](#the-volume)) |
| **All TGs** | one value set on every TG at once: voice, bank, volume, pan, cutoff, channel and others (Porta Time is the portamento's) |
| **MIDI** | Thru In and Thru Out; Learn: Learn CC, Learn Mode, Learnt CCs, Forget CCs, Save as File ([controller files](#controller-files)) and Knob Pickup ([MIDI learn](#midi-learn)); [Tempo, Time Sig and Clock](#tempo-and-midi-clock) |
| **Venue EQ** | an equalizer for the room ([The venue EQ](#the-venue-eq)) |
| **Screen** | only with an [HDMI screen](#hdmi-screen): Dashboard, Theme, Blank After (black after so many minutes with no input), Side Margin and Top Margin. Each is kept |
| **Undo** | the last change made in the menus, or the last performance loaded, put back: line 1 says which it is |
| **Panic** | every note off, a loop or an arpeggio stopped, the effects silent |
| **Problems** | what MiniDexed left out or could not do ([Problems](#problems)) |
| **Lock** | the knobs, buttons and menus do nothing, but a button for `panic`, until one of them is held for two seconds: for a box [among strangers](playing_together.md#several-people-at-one-box) |
| **SD Card** | only with a card that is [read-only](#read-only-iron-and-lockdown) or [in RAM](#the-card-in-ram): unlock it, or write to it |
| **Record** | only if `record.mode` was not `"off"` at the start: Save, Rec/Stop (once it has stopped, it saves what is not saved yet, then starts again), Mode (from a start to a stop, or always the last `record.seconds`; it asks before it lets go what is not saved), Drive (Auto, the SD card, or a USB drive by its name: `record.target`), Next file, Saving (mute, or in the background: `record.save`) ([Recording](#recording)) |

| In a TG's menu | |
|---|---|
| **Voice**, **Bank** | each is loaded as you turn to it |
| **Library** | your collections of voices ([The library](#the-library)) |
| **Synth** | only in a kernel with [other synths](#other-synths): which one the TG plays |
| **Edit Voice** | every parameter of the voice. On the DX7: OP1 to OP6, then the algorithm and feedback, the menus Pitch EG and LFO, and the rest; on the others, what the synth has, with each note's Routes in a menu of their own. Then Name; Store, into a bank; Keep, into your favourites; Init Voice, a plain sound to start from (the DX7's is one sine); Randomize |
| **Volume**, **Pan**, **Reverb Send**, **Delay Send**, **Detune** | the mix |
| **Mute/Solo** | *Heard*, *Solo* or *Muted*, for playing and listening. [More below](#mute-and-solo) |
| **Overdrive** | the TG's own drive |
| **Cutoff**, **Resonance**, **Filter** | Filter has Mode, Drive, Output and Poles as well ([The TG's filter](#the-tgs-filter)) |
| **Scale** | the TG's own tuning ([Microtuning](#microtuning)) |
| **Pitch Bend**, **Portamento** | Bend Range and Bend Step; the glide's Mode, Glissando and Time |
| **Poly/Mono**, **Polyphony**, **Phase** | one note at a time or many, how many at most, and (on a DX7) where each note's wave begins |
| **Drone** | the notes you play go on until you play them again, or turn this Off ([how](playing_together.md#a-drone)) |
| **Modulation** | for each of Mod. Wheel, Foot Control, Breath Control and Aftertouch: how far it goes (Range), and which of the DX7's three it moves (Pitch, Amplitude, EG Bias) |
| **Channel**, **Device** | the MIDI channel, and the input the TG plays from, by its name ([MIDI devices](#midi-devices)) |
| **DX7 Exchange** | only on a DX7: voices and banks to a [real DX7](#with-a-real-dx7) and from one (Send Voice, Get Voice, Send Bank, Get Bank, Port, Channel) |
| **Note Limits** | the key range (Low, High, Split: Select, then play the key), Shift, every Nth note (Every Nth, and then Which Nth), Priority (only in mono: which of several keys held sounds), the velocity range (Vel Low, Vel High), and the [fades](#soft-layers) of both (Fade, Fade Curve, Vel Fade, Vel Curve) |
| **Unison** | Voices: this TG and up to seven after it play the same voice, in place of what they had. Detune and Spread: how far apart in pitch, and left to right |
| **Output Delay** | the whole TG sounds this many ms late |
| **Compressor** | the TG's own: On, Pre-gain, Threshold, Ratio, Attack, Release |
| **Response** | [curves](#response-curves) for the velocity and each controller |

**An effect's amounts are in per cent** (50% is 0.5 in a file), and what has a unit shows it: ms, Hz, dB, cents, semitones. An item that would do
nothing now is not in its menu: Which Nth while every note plays, the TX81Z's items of a DX7 frequency, Dattorro's while the reverb is the plate.

**To find an item** on the HDMI screen, press Ctrl+F in a list and type part of its name, or of its menu's. It finds the settings that only the file has as well ([keys](quickstart.md#3-find-your-way-round)).

**What cannot be undone asks first:** Overwrite, Use at start, Delete, and Store where there is a voice already. It says No: turn to Yes and click, or
click No, or go back.

#### What is kept

| What you change | Where it is kept |
|---|---|
| The TGs' menus (but for Mute/Solo and DX7 Exchange), Effects, the macros, the tempo and time signature, the first thru route | in the performance: Performance → Save keeps them, and loading another without saving loses them |
| Venue EQ | in `venue-eq.lua`, by itself |
| The CCs learnt | in `midi-learn.lua`, by itself |
| [The volume](#the-volume), PC Channel, Echoes Go On, scripts set to Always, Clock, Knob Pickup, Record's Mode, Drive and Saving, what is under Screen, and DX7 Exchange's Port and Channel | in `as-left.lua`, by itself |

What is in `as-left.lua` counts over the
[settings file](#the-settings-file) until you change that setting there: the later one counts. Delete `as-left.lua` to go by the settings file
alone. On a [read-only](#read-only-iron-and-lockdown) card all of these last until the power goes, and say so.

#### Mute and solo

**Mute/Solo** in a TG's menu stands at *Heard*. One step down is *Solo*: only the TGs at Solo are heard. One step up is *Muted*: this TG is not heard. A TG that another's solo silences
says `Another is solo`. *All TGs → Every TG Heard* ends them all.

No save keeps it, and the next performance has every TG heard. Meanwhile line 1 says so: `M:TG2` (not heard), `S:TG2` (soloed), and `TG Mute` or `Solo` where it names no TG. (`X:TG2` and `MUTED` are for
the whole output.) So does the HDMI dashboard. A muted TG's notes go on unheard, so it takes as much of the processor as before. For buttons, keys and CCs there are the actions `tg_mute:N`, `tg_solo:N` and `solo_off` ([Controls](#controls)).

#### Names, undo and the start-up sound

**To enter a name with a knob** (Edit Voice → Name, Performance → Save → New): turn for the letter, press and turn to move along
the name, and click to save a new performance. Long press goes back. A PC keyboard types it.

**To take a change back with a knob,** go back to a list (click, or a long press), then press and turn left: the last change made in the menus is
undone, whichever menu it was in, and the display says which. Again: the one before. To the right: made again. (`menu_press` does it, as
the menu knob comes; a `press_turn` of your own does what you gave it. A button can have `undo` and `redo`.) What is written to the SD card
(a save, a voice stored, a CC forgotten) is not undone.

**Use at start** writes `performance.lua`, the performance that the Pi starts with (it was called Save as default: a `goto:` with that name still finds it).
It keeps the name it had, in the file (`name = "Piano + Pad"`), and is called so in the list too, as number 1 of bank 1.

### Controls

(A knob or button that does nothing: [Wiring](wiring.md) finds out why.)

Buttons and encoders run **actions**. Each control has triggers, and each trigger names an action:

| Trigger | When |
|---|---|
| `click`, `double_click` | pressed and let go, once or twice. How quick a double click is: `controls.double_click` (400 ms) |
| `long_press` | held for `controls.long_press` (400 ms) |
| `hold` | held for the control's own `hold_time` in ms, whatever the press did before |
| `press`, `release` | at once, as it goes down and comes up: a foot switch as a sustain pedal is `press = "set:sustain=127", release = "set:sustain=0"` |
| `turn`, `press_turn` | an encoder turned, or turned while it is pressed |

```lua
controls.encoders = {
  { clock = 10, data = 9, switch = 11,
    turn = "menu", press_turn = "menu_press",
    click = "select", double_click = "home", long_press = "back" },
}

controls.buttons = {
  { pin = 23, click = "mute" },
  { pin = 24, click = "volume_up:4", long_press = "volume_down:4" },
  { pin = 27, click = "tune_up", long_press = "tune_reset" },
}

-- Buttons sent as MIDI CCs from a controller: in the CC map
controls.midi_channel = 16      -- the channel they come on (default: any)
midi.cc[46] = "action:down"     -- a click
midi.cc[20] = { click = "mute", long_press = "panic" }
```

Each button goes from its pin to ground, and so does an encoder's switch.

- **Encoders and buttons are lists.** `controls.encoders = { ... }`
  replaces the whole list, the menu knob too, so give all you have.
- **An encoder that takes two clicks of the knob to move
  one step** needs `resolution = "half"`; one that takes four, `"quarter"`.
- **The menu knob, held down for two
  minutes, restarts the Pi** (as it comes: `hold = "reboot", hold_time = 120000`).
- **A long press of the volume knob is a panic:** a note
  that hangs, an arpeggio or a loop stops (`long_press = "panic"`; on a [board](#board-presets) with a Back button and no volume knob, a long press of Back).

A MIDI button is pressed at 64 and more, and let go below. Its controller must send both: one that sends 127 at each press and
never a 0 (some foot controllers do, if they are not set otherwise) is held down for ever after the first.

`name:amount` passes an amount, as in `volume_up:4` above.

A trigger can also run a list of actions, in order: one button for a scene,

```lua
controls.buttons = {
  { pin = 23, click = { "perf:2", "set:reverb.level=0.6", "set:tg3.volume=0" } },
}
midi.cc[20] = { click = { "mute_off", "perf:1" } }
```

The actions:

| Group | Actions |
|---|---|
| Menu | `select` `back` `home` `up` `down` (a knob's step: `up` is the next item of a list, or a value more) `arrow_up` `arrow_down` (an arrow key's: `arrow_up` is the item before, or a value more) `press_up` `press_down` `program_up` `program_down` `perf_up` `perf_down` (the next performance of the bank, or the one before) `bank_up` `bank_down` `tg_up` `tg_down` `menu` `menu_press` `undo` `redo` (the last change made through the menus, back or again) |
| Menu screens | `goto:PATH`: show a menu item by its names, from Home if PATH starts with `/` (`goto:/TG1/Voice`, `goto:/TG1/Note Limits/Low`, `goto:/Effects`) |
| Sound | `mute` `mute_on` `mute_off` `volume_up` `volume_down` `volume` `tune_up` `tune_down` `tune` `tune_reset` `panic` (every note off; mute, a panic and the volume say what they did; turned up, a muted sound is heard) |
| One TG | `tg_mute:N`: TG N silent, or heard again; `tg_solo:N`: only it (and others soloed), or all again; without a number, the TG whose menus are open. `solo_off`: none is soloed. As Mute/Solo in [its menu](#the-menus) |
| Tempo | `tap`: tapped in time, twice or more, it sets the tempo (Tempo in the MIDI menu, 30 to 300 bpm): the mean of the last four times between taps. After two seconds without one it begins again. While a MIDI clock drives, it changes nothing and says so. `Save` keeps the tempo with the performance |
| The panel | `lock` `unlock`: its knobs, buttons and menus do nothing but `panic`; one held for two seconds unlocks it too |
| Voices | `voice_keep`: the voice of the TG whose menus are open (else TG 1) into the [favourites](#the-library); `voice_keep:N`: TG N's |
| Recording | `record_start` `record_stop` `record_toggle` `record_save` `record_abort` (see [Recording](#recording)), `play_recording` (the last recording's MIDI file, or stop it) |
| PC keyboard | `octave_up` `octave_down` (the notes its keys play; the keypad's * and /) |
| System | `reset` `safe_reset` `reboot` `save_log` (the recent log to `minidexed.log` on the card), `sync` (what has changed in [RAM](#the-card-in-ram) written to the card), `reboot_normal` `reboot_readonly` `reboot_iron` `reboot_lockdown` `reboot_headless_lockdown` (restart in that [mode](#read-only-iron-and-lockdown), for that boot only) |
| HDMI screen | `help` (the keys' help over the screen, or gone again), `console` (the screen's Lua console takes the keys, or gives them back), `console_view` (a Lua console over the whole screen, or the dashboard again), `wiring` (what was found of the wiring, or gone again, while [pinsafe](wiring.md) runs), `screen_off` `screen_on` `screen` (black, shown, or the other), `log_page_up` `log_page_down` (a screen of the log back or forward; an encoder: one a detent) `log_follow` (the newest lines again), `table_page_up` `table_page_down` (a page of the screen's tables back or on; an encoder: one a detent) |
| MIDI learn | `learn` (the next control moved moves the parameter shown) `learn_mode` (on or off) |
| Checkpoints | `checkpoint_save:N` `checkpoint_restore:N`: keep the whole configuration in slot N (1 if not given), and go back to it |
| Settings | `set:cutoff+5`, `set:tg2.volume=100`, `set:tg1.voice=5`, `set:tg3.channel=omni`, `set:portamento.mode=full_time`, `set:reverb.level-0.05`: set any TG setting of the performance file, in its form (every TG, `all.` too, or `tgN.` for one), or an effect's parameter, or step it (on an encoder, each detent steps it). Also a [macro](#macros) (`set:macro1+4`) and the other names that a CC can have |
| Controls | `set:sustain=127`, `set:tg2.mod_wheel=64`, `set:expression=100`: a performance control, as its MIDI CC sets it (0-127) |
| Performances | `perf:N`: select performance N of the bank; `perf_bank:N`: select bank N and its first performance (`{ "perf_bank:5", "perf:3" }`: the third of bank 5); `perf_reload`: load the current performance again as it was saved last (your edits since then go). It brings back the sound when a controller or DAW has left volumes at 0 or channels off, which a panic does not touch |

Scripts can add more actions (see [using_lua.md](using_lua.md)).

**Pin clashes:** if a control uses a pin that the LCD, I2S, I2C, SPI or serial MIDI
already uses, a warning is logged and the control is left out. An HD44780 on GPIO
pins (`display.type = "hd44780"`) uses pins 4, 17 and 22-25. The [pinout in the wiring guide](wiring.md#pinout) shows a setup where everything fits.

### Game controllers

A USB game controller works the menus and plays as soon as it is plugged in by its lead (not by Bluetooth). Hold X to hear a chord. There may be up to four (`upad1` to `upad4`).

| Pad | Its buttons |
|---|---|
| Xbox 360, wired, of any maker; a Logitech F310 or F710 with its switch at X; 8BitDo's as an Xbox pad | all, by name |
| Xbox 360, by Microsoft's wireless receiver | all, by name; one pad |
| Xbox One, Series S and X, wired, of any maker | all, by name; not Share, nor the Elite's paddles |
| PS3 (DualShock 3) and PS4 (DualShock 4) | all, by name |
| PS5 (DualSense) | all, by name; no light, no rumble |
| Switch Pro | all, by name; Plus is Start, Minus is Back, and A is on the right, as Nintendo has it |
| any other USB pad (HID) | its D-pad (unless the pad sends it as a stick); the rest are `b1`, `b2`, ... and `axis1`, ..., to be bound, or [named by a script](using_lua.md#a-game-controller-your-own-way) |

**None of them has been tried here with a real pad:** nobody working on this has one. The drivers were checked against what is published of each pad's reports. If you have one, please
[say how it goes](https://github.com/johnhw/LuaMiniDexed/issues), good or bad: the pad's maker and name, and the lines of the log with `usb` and `upad` in them.

| Control | Does |
|---|---|
| X (Square) | a chord while it is held: C3 Bb3 D4 Eb4 G4 (a C minor ninth), on `gamepad.channel` |
| Left stick | sideways the pitch bend; up the mod wheel; down nothing |
| LT, RT (L2, R2) | the sustain pedal; aftertouch, the pressure on the keys |
| LB, RB (L1, R1) | the performance before, after: the display says its name |
| D-pad up, down | up and down a list, as you read it; on a value, more and less (held: repeats) |
| D-pad right, A | select |
| D-pad left, B | back |
| Back (Select, Share, Minus) | home |
| Y with LB, RB | the TG before, after |
| Y with LT, RT | the program before, after |
| Start (Options, Plus) | **panic**: every note off, every TG and effect silent; an arpeggio or a MIDI file being played stops |
| Back with Start (Minus with Plus) | a reset: MiniDexed starts again, and what is not saved is gone |
| Y with up, down | as turned with the switch held: in a list, down undoes the last change made in the menus, up makes it again |
| Guide (Xbox, PS) | the help page on the HDMI screen |

The right stick and the sticks' clicks are free. All that a pad holds ends when it is pulled out, at a panic, and when another performance comes.
LB and RB leave what you changed in a performance and did not save; an undo (Y with down, in a list) brings it back.

A performance whose [modulation](#modulation) uses one of a pad's controls sounds as it did before pads played: that control plays nothing there, unless it is bound on purpose.
A pad of the table's last row has the D-pad only, until a script names its buttons and axes: then it has all of this.

The buttons are named the same on every known pad (Cross is `a` on a PS4 pad). With
the menus on the HDMI screen, the D-pad, A, B and Back move through them as the PC
keyboard's arrows, Enter, Esc and Home do. On a number, though, Back goes home and leaves the number as it is, A opens no field to type in: ← and → change it, and A
on a note limit waits for a key to be played. On an LCD or a small display, A on a value goes back to the list. A page over the menus (the help, the Lua console, the walkthrough) has those
buttons while it is open: B closes the first two, and is "try again" in the walkthrough, where A is "yes".

Bindings change any control: an action (as for [Controls](#controls)), a note or a chord (up to 8 notes) while it
is held, a CC (127 held, 0 let go), `"bend"`, `"aftertouch"`, or `false` for nothing. `"held+button"` is a
button pressed with another held. The sticks (`left_x`, `left_y`, `right_x`, `right_y`) take a CC, `"bend"` or `"aftertouch"`, and move it with how far they are pushed, to
the right or up (a bend: both ways). So do the triggers (`lt`, `rt`), which take what a button takes as well:

```lua
gamepad.bindings = {
  x = "mute",
  a = "note:60",                -- note 60 while held (on gamepad.channel)
  b = "chord:60+64+67",         -- C major
  lb = "cc:64",                 -- a sustain pedal
  right_y = "cc:74",            -- the right stick, up: the cutoff
  left_x = false,               -- no pitch bend
  lt = "program_down",
  ["y+start"] = "safe_reset",
  guide = false,
}
gamepad.dead_zone = 0.12        -- of a stick's travel, read as the middle (a trigger's: as let go)
gamepad.channel = 1             -- the channel of all that a pad plays
gamepad.enabled = true          -- false: the pad does nothing
```

**A stick that is not touched bends the pitch?** It does not come back to its middle: a larger `gamepad.dead_zone`.
**No sound from X?** The performance's TGs hear another channel than `gamepad.channel`.

The sticks, triggers and buttons are also [modulation](#modulation) sources:
`pad1_left_x`, `pad1_left_y`, `pad1_right_x`, `pad1_right_y` (-1 to 1, right and up
positive), `pad1_lt`, `pad1_rt` (0 to 1), `pad1_a` and the other buttons (0 or 1):

```lua
-- a performance: the right stick opens the filter, the left trigger is the mod wheel
mod = {
  routes = {
    { source = "pad1_right_y", target = "cutoff", depth = 40 },
    { source = "pad1_lt", target = "mod_wheel", depth = 127 },
  },
}
```

A performance can carry its own bindings, over the settings': `gamepad = { a = "note:48" }`
in the performance file. A script can do the rest (see
[using_lua.md](using_lua.md#a-game-controller-your-own-way)).

### MIDI

```lua
midi.thru = { { from = "umidi1", to = "ttyS1" } }   -- USB in -> DIN out (up to 32 routes)
midi.program_change = true       -- false: ignore program changes
midi.program_out = "ttyS1"       -- send menu voice changes out here
performance.select_channel = 16  -- program changes on ch 16 pick performances ("omni", "off")
```

`umidi1`, `ttyS1` and the other names are under [MIDI devices](#midi-devices).

#### Programs and banks

To select a voice, send Bank Select
(CC 0 and CC 32) and Program Change on the TG's channel. Bank 1 uses
0 and 0, bank 2 uses 0 and 1. Program numbers 0–31 choose a voice in
the selected bank. By default, 32–127 continue into the next three
banks. Set `midi.expand_pc_across_banks = false` to limit selection to
the 32 voices of the chosen bank. The display names the voice that came
(with several TGs on the channel, how many), and undo has the ones before.

To select a whole performance, send on the channel you set in
**Performance → PC Channel** (`performance.select_channel`). On that
channel, Bank Select chooses the performance bank, Program Change 0
chooses its first performance and CC 7 sets Master Volume. The one that
plays is not loaded again over changes that are not saved. The setting
defaults to `"off"`. [Walk through MIDI recall](performances.md#recall-with-midi)

#### What each CC does

As it comes:

| CC | Does | CC | Does |
|---|---|---|---|
| 0, 32 | bank select | 64 | sustain |
| 1 | mod wheel | 65 | portamento off or on |
| 2 | breath control | 66 | sostenuto |
| 4 | foot control | 69 | hold |
| 5 | portamento time | 71 | resonance |
| 7 | volume | 74 | cutoff |
| 10 | pan | 91 | reverb send |
| 11 | expression | 94 | detune |
| 46, 47 | the menus: down, up | 51, 52 | program up, down |
| 48, 49, 50 | back, select, home | 53, 54 and 55, 56 | bank up, down, and TG up, down |

`midi.cc` is that map, `[CC] = what`, for CCs 0-119 (120-127
are always the channel mode messages). The shipped file lists it;
change one entry with `midi.cc[21] = "resonance"`, or give the whole table. CCs 71 to 74 suit
[each synth](#other-synths) until you map them. What a CC can do:

| Value | What the CC does |
|---|---|
| `"cutoff"`, `"pitch_bend.range"` | a TG setting of the performance file, on the TGs of the CC's channel (scaled from 0-127 to its range; a true/false setting is on from 64); also `mod_wheel`, `breath_control`, `foot_control`, `expression`, `sustain`, `sostenuto`, `hold` (CC 69; on the DX7 it holds the last notes let go until the next key is struck, on the other synths it is a second sustain pedal), `portamento.switch` (CC 65: off, no glide), `bank_msb`, `bank_lsb`, `detune` (0: none) |
| `"tg3.volume"` | TG 3's setting, from any channel a TG listens to |
| `"all.expression"` | every TG's setting, from any channel a TG listens to |
| `"reverb.size"`, `"delay.level"` | an effect's parameter, from any channel a TG listens to |
| `"macro1"`, `"tempo"`, `"venue_eq.low_gain"` | a [macro](#macros), the tempo that plays, the [venue EQ](#the-venue-eq), from any channel a TG listens to. Every other [target](#what-can-be-moved) can be named here too |
| `"script.arpeggio.gate"` | a script's setting (as its menu has it), from any channel a TG listens to, once the script is loaded (one that no script has once the start-up is over is a problem: the menu's Problems) |
| `"-voice.env.rate4"` | any of the above the other way round, 0 for the most: a knob for how long, of a rate, which is how fast |
| `"action:program_up"` | an action (see Controls), when the CC goes to 64 or more, on `controls.midi_channel` |
| `{ click = "select", long_press = "back" }` | a MIDI button with several triggers, on `controls.midi_channel` |

```lua
-- one volume fader per TG on CCs 16-19 and 80-83
for tg, cc in ipairs { 16, 17, 18, 19, 80, 81, 82, 83 } do midi.cc[cc] = "tg" .. tg .. ".volume" end
midi.cc[11] = "all.expression"   -- one expression pedal for every TG
```

With `controls.midi_notes = true` the actions and buttons of `midi.cc` are notes of those
numbers instead of CCs.

**RPN and NRPN.** The registered parameters that DAWs and keyboards send work as they are, on the TGs of
their channel: the pitch bend's range (0:0), fine tuning (0:1, the TG's detune, a semitone either way) and coarse tuning (0:2, its note shift). For
a controller that sends NRPNs, say what each one moves, named as for a CC:

```lua
midi.nrpn = { ["1:20"] = "cutoff", ["1:21"] = "tg2.volume", ["2:0"] = "reverb.size" }
```

The key is the number's two halves (CC 99 : CC 98), or the whole of it (`[148]`). The value goes over the
parameter's whole range, finely if the controller sends the low bits too (CC 38 after CC 6). CC 96 and 97 step it up
and down. CC 6, 38, 96 and 97 stay free for `midi.cc` and MIDI learn: a CC that has something to do there does that.

#### MIDI learn

MIDI learn gives a knob, fader or encoder any job that the menus have: a TG setting, a
voice or operator parameter, an effect's parameter. [Step by step](quickstart.md#6-use-your-knobs-midi-learn). MIDI → Learn has:

| Item | What it does |
|---|---|
| *Learn Mode* | On: every parameter you open in the menus listens (line 1 says *Learn*, or `L:TG1` where it is one TG's). Move a control and it is learnt; go on to the next parameter and move the next control. Turn it Off when done: it turns itself off after two minutes in which nothing was learnt. It leaves alone what you play with (the sustain and other pedals, the wheels, expression, breath, bank select) and the buttons that work the menus (`action:...`): *Learn CC* takes those. |
| *Learn CC* | Learns one control for the parameter you showed last: Select, then move it. |
| *Learnt CCs* | Each CC learnt and what it moves (turn to go through them). Select asks what to do with the one shown: *Keep*, *Forget*, or, if it moves the value wrongly, say what it is: *A knob*, *An encoder* (it sends 1 up, 127 or 65 down) or *Encoder from 64* (65 up, 63 down). |
| *Forget CCs* | Select forgets them all: it asks first. |
| *Save as File* | A [controller file](#controller-files) of what was learnt from one USB device: turn to choose which, Select asks. There once something has been learnt from one. |
| *Knob Pickup* | On: a learnt knob does nothing until it reaches its parameter's value, so the sound does not jump at the first touch. The screen says where both are: `50, knob 78`. A button does not wait. Kept over a restart. |

**Two controllers** may send the same CC on the same channel. If they are USB devices with different names, each keeps its own job:
a knob is learnt with the name of the device it is on, at whatever socket. A new keyboard in the place of one that is not
plugged in any more does what the old one did. A knob on the serial input, or from the network, is not told apart. If a second knob is learnt for a value, both
move it, and the display says so (`CC21 and CC20`).

**Knobs only.** Notes and pitch bend are not learnt: `Knobs only (CC)`.

**Turn a knob a good way, or press a button and let it go.** A control is learnt once it has really moved: 4 steps
of its 127 or more, or three clicks of an endless encoder. So a worn knob that jitters by a step is
not learnt in place of the one you turn, and what was already moving when you pressed Select is left out until it
rests for half a second. A button that you hold is learnt after a second and a half.

If one control moved, it is learnt, even if it already did something (the screen says what it was: `was cutoff`). If
several moved (a hand that brushed another), the one that went farthest is, though one that does nothing yet goes first if it went at least half as far.
If it is not plain which you meant, the screen says `Several moved`, and it listens again. Of a control
that sends two CCs for one fine value (such as 20 and 52), the first is learnt. A learnt CC replaces what the CC map did
with it, on its channel, and no TG gets it.

`Not learnt: It sends NRPNs` means that the control is set to send NRPNs, which share their CCs with one another: set it to send a plain CC, or name
its number in `midi.nrpn`. `CC50 Menu key` means that this CC works the menus: use *Learn CC* for it, or give the knob another CC.

Endless encoders that send relative values are found as they are learnt (the screen
says `rel`): those that send 1 up and 127 or 65 down, and those that send 65 up and 63 down.
A knob that jumps the value when you first touch it can wait instead: *Knob Pickup* in MIDI, Learn, or
in `minidexed.lua`, where a new card has it on (a card set up before 1.7 stays as it was):

```lua
midi.learn_pickup = true   -- a learnt knob moves its parameter only once it reaches its value
```

What is learnt is kept in `midi-learn.lua` on the card, one line a CC; it can be edited
(`mode = "relative"` or `"offset"` for an encoder). A file with a mistake in it, such as a bracket
left out, is said in Problems and not lost: the next CC learnt puts it aside as
`midi-learn.lua.bad` before it writes a new one (the venue EQ's `venue-eq.lua` the same). What a newer version wrote there and this one does not know is kept. The actions `learn` and `learn_mode`
do the same as the menu items, from a button.

#### Controller files

A controller file says what is on a keyboard or a box of knobs, by plain names. It is `SD:/controllers/NAME.lua`, and is used by itself as
soon as that device is plugged in. Nothing has to be set, so a friend with the same keyboard only copies the file:

```text
return {
  usb = "Oxygen 61",                  -- what the device calls itself (the menus' name for it), or a list of names
  about = "Knobs C1 to C8 and the faders",
  feedback = true,                    -- only if it has LED rings or motor faders (below)
  controls = {
    knob1 = { cc = 20 },                                -- on any channel
    knob2 = { cc = 21, channel = 1, mode = "relative" }, -- an encoder (or "offset": see above)
    fader1 = { cc = 40 },
    button1 = { cc = 50, button = true, path = "tg1.mono" }, -- (it sends 127 and 0)
    fader9 = { cc = 48, path = "reverb.size" },         -- its own target, as MIDI learn has it
  },
}
```

**Make one on the box:** learn the knobs, then *MIDI → Learn → Save as File*. A knob learnt for a macro gets the name that the table
below has for it. If the device has a file already, what it says of other controls stays, and the one before is kept beside it (`NAME.lua.bak`).

**What the names do** is one table for all devices, `midi.controls`. `knob1` to `knob8` are the performance's macros 1 to 8 (its `mod` table: [routes](#modulation) say what each moves), and
`fader1` to `fader8` the volumes of TGs 1 to 8, until you say otherwise. Any other name does nothing until it is given something:

```lua
midi.controls = { knob8 = "reverb.size", button1 = "tg1.mono", fader8 = false }   -- the names not here do as before; false: nothing
```

**LED rings and motor faders:** with `feedback = true` the values go back to the device as CCs, whatever changed them: another performance, the menus,
another knob. So after a load each ring and fader is where the sound is. Most such controllers have a setting that lets CCs move them ("MIDI feedback", "external LED
control"). It has been checked by what is sent, not yet with such a controller.

**Which goes first,** when several say something of one CC: what you have learnt, then the controller file, then `midi.cc`. The serial MIDI input
does not know what is plugged into it: name its file in `midi.din_controller = "oxygen61"`. The file is run as a settings file is: it cannot
read or write the card, so it is safe to take one from somebody else.

#### Tempo and MIDI clock

The tempo is the beat that scripts (arpeggios, sequencers), LFOs and echoes keep time by.

```lua
tempo.bpm = 120            -- the internal tempo; a performance may set its own (tempo = 96)
tempo.time_signature = "3/4"  -- how long a bar is (as it comes: "4/4"); a performance may set its own (time_signature = "6/8")
tempo.source = "auto"      -- "auto": the MIDI clock while one comes in, else the bpm;
                           -- "internal": the bpm only; "midi": the MIDI clock only
tempo.swing = 50           -- 50 straight, 67 a triplet feel
tempo.clock_out = "ttyS1"  -- send the internal clock out (24 a beat, start/stop)
```

**The time signature** says how long a bar is: for the looper, for a sequence's loop, and for a cue, a sequence or a script sent over FTP that waits for the next bar.
A beat stays a quarter note, for the bpm too: a bar of 6/8 has 3 beats, one of 7/8 has 3.5. Bars are counted
from the Start. MIDI clock does not say which signature it has, so set it here, not on the sequencer alone. A MIDI file that states its own signature is counted in its own bars.

**To tap the tempo,** give a button, a key or a CC the action `tap` (`midi.cc[20] = "action:tap"`). To put it on a knob: `midi.cc[21] = "tempo"`.

The MIDI menu has *Tempo*, *Time Sig* and *Clock* (the source). The first two are saved with the performance. On the console,
`tempo` shows them and the beat, whose MIDI clock is followed and whether it still arrives; `tempo 96` sets the bpm and `tempo 3/4` the
time signature. It also starts and stops the transport. The log says when a clock comes, is lost, or another device's takes over.

**A clock that is lost** with no Stop, as when a cable comes out, is said on the display. With `"auto"` the beat goes on at the tempo that
the clock had, until it is back, or you set another tempo or load a performance that has one of its own. With `"midi"` it waits.
The console's `running` is the last Start or Stop, and a cable pulled out sends no Stop.

A clock alone gives the tempo and not the place in the song. When MiniDexed is started, or plugged in, while the sequencer
runs, press Start on it again, or Stop and Continue on one that sends its Song Position.

With `"auto"`, a clock coming in from the `clock_out` device is ignored: it is our own
clock echoed back (a DAW's MIDI thru, a merge box), which would otherwise take the beat
and stop the clock going out. Of several devices that send a clock (a DAW may send its own to
every port), the first is followed until it has been silent for half a second. Start and Stop
from a device that sends no clock, such as a keyboard's Play button, act on the internal
tempo; they are not sent out of `clock_out`.

#### MIDI devices

A MIDI channel is 1-16, `"omni"` or `"off"`. A pin or address that is not
connected is left out (`nil`), never 0. A number out of its range is kept to the
range, with a warning in the log.

The device names are:

- `umidi1`: the first USB MIDI device (`umidi2` the next, up to four, two on a Pi 1 to 3 and
  Zero; one more is not used, and the log says so);
- `ttyS1`: the serial (DIN) port. A System Reset (`FF`) here counts only if a second one comes
  within a second: noise on the line can look like one;
- `rtp`: RTP-MIDI (AppleMIDI) over the network;
- `udp`: MIDI over UDP;
- `web`: the patch editor's [live page](patch_editor.md#the-ways-to-connect) by the network;
- `ble`: MIDI over Bluetooth ([an experiment](#midi-over-bluetooth), in no release);
- `osc`: notes and controllers that come by [OSC](#osc);
- `ukbd1`: a USB PC keyboard; `upad1`: a [game controller](#game-controllers).

Use these names in the files. The menus (a TG's Device, Thru In and Thru Out) show names that people know: a USB keyboard's own, such as
*Keystation 49*, or *MIDI DIN* for `ttyS1`, *Network MIDI*, *UDP MIDI*, *Browser* (the live page by the network), *Bluetooth*, *PC keyboard*. Two alike have their
number after them: *Keystation 2* is `umidi2`. A USB device that does not say what it is stays *umidi1*. `umidi1` is whichever was
found first, so with several keyboards look at Device again after you plug them in anew.

**Plug in before you play.** While a USB device is being set up, the notes wait: 0.2 s for a
keyboard, 0.3 s for a drive (up to 2 s for a slow one), 0.5 s for a PS4 pad, most of a second for a hub
with two devices in it. What is played meanwhile sounds after it. A device that does not answer
costs 3 s and more, and the log names it.

When a device goes, what it left held is let go: its notes and pedals, and the pitch
bend, mod wheel, breath, foot, expression and aftertouch it moved go back to rest. For
USB that is when it is unplugged; for the network, when the network goes down (and for
RTP-MIDI when its session ends, a minute and a half after a sender that just disappears; for
OSC its notes and pedals, also when OSC is turned off).
A DIN lead pulled out says nothing, but most keyboards send active sensing: once one
has, half a second of silence from it counts as unplugged (1.5 s for the network). A
byte garbled on the serial line lets go too, as it may have been a note off. A
keyboard that sends no active sensing is left alone: if its lead comes out with keys
down, plug it in again and press them, or send a panic.

The MIDI menu can also set the thru route, and so can each performance. When a route changes, the device it sent to
gets pedal up and All Notes Off on every channel, as the note offs of keys still down would go elsewhere.

The other settings of MIDI (program changes, All Notes Off, voice dumps, what thru leaves out) are in
[Every setting](settings.md#midi), and so is [`usb.gadget`](settings.md#usb), which makes the Pi a USB MIDI device for a computer.

#### MIDI over Bluetooth

**Experimental, and in no release.** It is there for those who
[build a kernel](../notes/build.md) with it, for a Pi 3 or 4. It has been tried on a Pi 4 with an iPhone or iPad: it connects without pairing, and Wi-Fi beside it is as fast as before. Not tried yet: a Mac, Android, Windows, and other Pis.
If you try it, please [say what happened](https://github.com/johnhw/LuaMiniDexed/issues), also when it works.

With `bluetooth.midi = true` a tablet, a phone or a computer finds the Pi by its `network.hostname` and plays it without a cable (MIDI over
Bluetooth Low Energy). To it, it is the device `ble`, with thru, hooks and a clock as any other.

1. **The kernel,** built with `BLE=1` ([how](../src/ble/README.md)).
2. **`enable_uart=1` in `config.txt`,** under `[all]`. It holds a clock still by which the Pi talks to its Bluetooth chip.
   Serial MIDI stays on its pins.
3. **The chip's firmware** in `firmware/` on the card, under the chip's name: `BCM4345C0.hcd` for a Pi 3 A+, 3 B+ and 4, `BCM4345C5.hcd` for a Pi 400, `BCM43430A1.hcd` for a Pi 3 B. They are in Raspberry Pi's
   [bluez-firmware](https://github.com/RPi-Distro/bluez-firmware/tree/master/debian/firmware/broadcom), under Cypress's licence, which is beside them: you may use them with that chip. (A Zero 2 W: `SYN43430A1.hcd` or `SYN43430B0.hcd` from
   `synaptics/` there, renamed to `BCM43430A1.hcd` or `BCM43430B0.hcd`.) MiniDexed does not bring them.
4. `bluetooth.midi = true`, and a start. After some seconds the log says `to be found as ...`. Connect in the app or the system's MIDI settings, not in the general list of Bluetooth devices: on a Mac in Audio MIDI Setup, on an iPad in the music app.

- **Anyone within some ten metres can connect and play:** there is no pairing. One at a time. The [live page](patch_editor.md#the-live-page) can set every parameter this way. Scripts and performances sent as SysEx are refused, unless `lua.script_sysex_network` allows them.
- **Notes come up to 15 ms late,** each by another amount: the tablet or computer decides how often it sends. That is fine for pads, sequences and knobs, and felt in fast playing. A cable is better.
- It is off in a safe boot and the lockdowns. After a fault it stays off until the next start, with the reason in the menu's Problems; the sound goes on.
- On the console, `bluetooth` shows all there is to know about it: **please send these lines with a report.** `bluetooth on` and `off` switch it at once, `bluetooth ask` only asks the chip what it is.

### SysEx

What MiniDexed understands, from any input, besides [its own messages](#operator-waves-over-sysex) and those of
[scripts and parameters](using_lua.md#asking-the-synth-over-midi):

| Message | Does |
|---|---|
| A DX7 voice (`F0 43 0n 00 ...`) | plays it on the TGs of channel `n` (0-15) |
| A DX7 bank (`F0 43 0n 09 ...`) | saves it as a new voice bank ([Voices](#voices)) |
| A DX7 parameter change (`F0 43 1n ...`) | changes the voice as it plays |
| A DX7 voice request (`F0 43 2n 00 F7`) | answered with the voice of the first TG on the channel |
| A DX7 bank request (`F0 43 2n 09 F7`) | answered with the 32 voices of the bank that TG has selected, as they are stored |
| A TX816's performance parameters (`F0 43 1n 04 pp vv F7`) | mono, pitch bend, portamento, controllers, volume, tuning |
| Universal Master Volume (`F0 7F 7F 04 01 ll hh F7`) | the master volume |
| MIDI Tuning Standard: a bulk dump, or changes of single notes | tunes every TG, until a System Reset |
| Identity Request | [answered](#identity-request) |

#### With a real DX7

**DX7 Exchange,** in the menu of a TG that plays a DX7 voice, sends the voice, or the 32 of its bank, to a real DX7, and gets them from one. **This has been checked by the messages alone, not yet with a real
DX7:** try it first with a sound that you have a copy of.

Connect MIDI out to the DX7's in, and its out to an input here. Set *Port* (`midi.voice_dump_device`) and *Channel* (`midi.dx7_channel`), the DX7's MIDI
channel. On the DX7, make system information available ("SYS INFO AVAIL", with the MIDI functions) and switch its memory protection off; it refuses voices otherwise.

- **Send Voice:** what a DX7 has not (operator waves, TX81Z tuning, key curves, the filter, the overdrive) is asked about first: "Lose waves?". It would sound different
  there. An operator that is off is sent with an output level of 0, which sounds the same.
- **Send Bank** sends the bank as it is stored, all 32 voices, **over those in the DX7's memory**. Save them first, with Get Bank.
- **Get Voice, Get Bank** ask the DX7. Some answer (the TX7's manual describes it); for the first DX7 no manual that we found says so. After a second and a half (a bank: three) the display says "Send it now": send
  it from the DX7's own panel within a minute. The next voice that comes, on any channel, goes to this TG, and Undo has the one before back. A bank is
  saved as a new one, and its number is shown. Another press stops the waiting.

### Network

For a wireless setup, follow [Wi-Fi in the Quick start](quickstart.md#wi-fi).
The card needs the `firmware/` folder and a completed
`wpa_supplicant.conf`. For a wired setup, set
`network.type = "ethernet"` and connect the cable before booting.

Use `network.enabled = true` to start the network. It is already on in the
release card's settings. Enable the services you intend to use. For example,
these lines turn on two services for live coding over a wired connection.

```lua
network.enabled = true
network.type = "ethernet"
network.ftp = true
network.telnet = true
```

By default, DHCP gives the Pi an address. It announces the hostname
`MiniDexed.local`. The display and dashboard's Network panel show the name
or address once connected. Use the address if your computer can't resolve
a `.local` hostname.

**Several instruments on one network.** Give each a different
`network.hostname` for predictable names. You can set `unit.name = "tiger"`
to give a unit a visible suffix such as `MiniDexed-tiger.local` and a
matching `recordings/tiger/` folder. If two claim the same name, the one
that starts later appends an animal based on its serial number. If needed,
it also appends part of the serial number. DHCP uses `network.hostname`.

For a fixed address:

```lua
network.dhcp = false             -- (with it true, the address is not used, and a problem says so)
network.ip_address = "192.168.1.50"
network.subnet_mask = "255.255.255.0"
network.default_gateway = "192.168.1.1"
```

(`network.default_gateway` is needed only with `network.local_only = false`, below.)

`network.enabled` is the master switch. While it is off, the network device is not
started and nothing listens, whatever the other settings say. With it on, each service has
its own switch, so you can run only what you need:

| Setting | As it comes | What it opens |
|---|---|---|
| `network.ftp` | off | the card's files, over FTP |
| `network.telnet` | off | the console |
| `network.osc` | off | [Open Sound Control](#osc) |
| `network.rtp_midi` | on | MIDI from a Mac, iOS or rtpMIDI |
| `network.udp_midi` | off | MIDI over UDP. It goes out to `network.udp_midi_address` (not set: to the whole network; `"0.0.0.0"`: nowhere) |
| `network.web_midi` | off | MIDI for the patch editor's [live page](patch_editor.md#the-ways-to-connect) |
| `network.mdns` | on | the name `HOSTNAME.local` |
| `network.syslog` | off | the log, sent to a computer |

Their ports, addresses and passwords are in [Every setting](settings.md#network).

By default, `network.local_only` limits services and scripts to the
Pi's own subnet. If your computer is on a separate subnet, put both on
the same one, or set `network.local_only = false` and restart to allow
traffic through the router. LuaMiniDexed works without internet access.

Devices on the same network can reach the services you enable. Use a
trusted network and set an FTP password if you enable file transfer.

**Telnet.** With `network.telnet` on, `telnet HOST` (or PuTTY, in telnet mode) gives the console of
[`docs/using_lua.md`](using_lua.md) over the network: the log, and every command, `lua` included. There is
no password, so turn it on only on a network you trust. One client at a time; Ctrl-D
closes. `network.telnet_port` changes the port (23).

**FTP.** The user and password are `admin` and `admin` until you set `network.ftp_user` and
`network.ftp_password`; the log warns while the password is the default. FTP sends them
unencrypted, so it too is for a network you trust.

An upload replaces a file only once all of it has arrived; a cancelled or broken
transfer leaves the old file as it was. (So a program that uploads must keep its control
connection open until the reply to the transfer, as FTP programs do: one that closes both
at once looks like one that was killed.) If the power goes in the instant the new
file takes the old one's place, the next boot puts the old one back (in the card's
top folder, where `config.txt`, the kernel and `wpa_supplicant.conf` are; Lua puts
back its own files). Even so, don't switch off while a kernel or `config.txt` is
being sent: the Pi's firmware reads those before MiniDexed can repair anything.

A rename moves a file within the card, or within the USB drive, but not from one to the other
(553): copy it, then delete the first.

### OSC

With `network.osc = true`, MiniDexed takes Open Sound Control on UDP port 8000, from a
control surface (TouchOSC, Open Stage Control), a live-coding system or any program. The
addresses follow the names used everywhere else:

| Address | Arguments | Does |
|---|---|---|
| `/midi/note` | `ch note [vel]` | a note on (velocity 100 if left out; 0: note off) |
| `/midi/note_off` | `ch note` | a note off |
| `/midi/cc` | `ch cc value` | a control change |
| `/midi/program` | `ch program` | a program change (0-127) |
| `/midi/bend` | `ch value` | pitch bend: a float -1 to 1, or an int -8192 to 8191 |
| `/midi/aftertouch`, `/midi/poly_aftertouch` | `ch [note] value` | pressure |
| `/midi/raw` | bytes, or an OSC MIDI argument | a MIDI message, but for the clock: Start, Stop and Clock bytes do not move the beat (`/tempo/...` does, while the internal tempo drives) |
| `/midi/release` | `[press]` | lets go the notes and pedals that OSC holds, and no others |
| `/tg/1/cutoff` | `value` | a TG's setting or voice parameter, in its own units (`/tg/2/op3/level`, `/tg/all/...`); `/tg1/cutoff` is the same |
| `/param/reverb/size` | `value` | any other parameter (effects, `master_volume`) |
| `.../norm` | `0-1` | either, as 0-1 over the parameter's range (`/tg/1/cutoff/norm`) |
| `/action/panic`, `/action/perf/3` | `[press]` | an action, as a button runs it (a 0 does nothing) |
| `/tempo/bpm`, `/tempo/start`, `/tempo/stop`, `/tempo/continue` | `[bpm]` | the tempo and transport |
| `/get/tg/1/cutoff`, `/get/param/...` | | answered with the value |
| `/ping` | | answered with `/pong` |

Channels are 1-16. A MIDI value sent as a float is 0-1, as a fader sends it, and as an int
MIDI's own 0-127, so either kind of controller works. Notes and controllers arrive as MIDI
from the device `osc`, so MIDI learn, the CC map, the modulation matrix and scripts' hooks
see them like any other MIDI. Answers go back to the sender's address and port, or to
`network.osc_reply_port` if set (TouchOSC listens on 9000). A bundle's messages run as
they arrive, and its time tag is ignored.

**A note left on.** When the network goes down, or OSC is turned off, what OSC holds is let go. A tablet that drops off
the Wi-Fi while the network stays up cannot be told from one that nobody touches: a note or a pedal it held sounds
on. Send `/midi/release` (from the tablet once it is back, or `send_osc("/midi/release")` on the console): it ends what came by OSC,
from every OSC sender, and leaves the MIDI inputs' notes alone, where a panic ends everybody's. Give OSC a MIDI channel of its own: a
note is one note, so the same key held on the same channel by a keyboard ends with it.

To give a control surface's own addresses a meaning, map them in a script:

```lua
local osc = require "osc"
osc.map["/1/fader1"] = { target = "tg1.cutoff", norm = true }  -- 0-1 over the range
osc.map["/1/rotary1"] = { cc = 74 }                              -- CC 74, channel 1
osc.map["/1/push1"] = { note = 60 }                              -- held: on; let go: off
osc.map["/1/push2"] = { action = "perf:2" }
osc.map["/1/xy"] = function(args, msg)                           -- two values from one control
  osc.run("/tg/1/cutoff/norm", osc.float(args[1]))
  osc.run("/tg/1/resonance/norm", osc.float(args[2]))
end
osc.map["/1/hello"] = function(args, msg)                        -- an answer to who asked
  osc.reply(msg, "/1/label", "here")
end
```

A script's addresses go when it is unloaded, and those it replaced are back. `osc.reply` answers the sender of a message;
`osc.send("192.0.2.5", 9000, "/1/label", "hello")` sends to an address you name. Both return `true`, or `nil` and why.
A whole layout, with cues that start on the bar: [A set from a tablet](tablet_stage.md).

`tools/osc.py --ip HOST /tg/1/cutoff 70` sends a message from a computer. OSC can change
anything, so like the console it is for a network you trust.

Network MIDI (RTP-MIDI, UDP) plays and sets anything a MIDI cable can, but scripts sent
over SysEx ([`tools/lua-sysex.py`](../tools/lua-sysex.py)) and its reboot command are refused from it: a script is
code, and may be stored on the card. `lua.script_sysex_network = true` accepts them.

### Recording

The recorder can save a WAV of the whole mix, plus MIDI and a copy of
the performance. Choose how much to keep before you begin.

| What you want to keep | Where to start |
|---|---|
| Something you just played | On a new release card, the recorder is already in loop mode. Choose **Record → Save**, check the duration and confirm. The built-in default without the release configuration is off. |
| A take with a clear beginning and end | In **Record → Mode**, choose **Start to stop**. Use **Rec/Stop** to begin and end the take. |
| A long take or a save while you play | On a supported Pi, choose **Record → Saving → Background** before starting the take. [Background recording](#recording-in-the-background) |

If the **Record** menu is missing, check `record.mode` on the card and
restart in a [boot mode](#read-only-iron-and-lockdown) that supports recording.

The settings, with the built-in default of each but the mode:

```lua
record.mode = "once"          -- once, loop, or off (the default)
record.save = "stop"          -- stop: the sound is muted while a file is written; background: play on
record.seconds = 600          -- once: the longest; loop: what a save keeps
record.format = "float"       -- float (32-bit) or 16
record.source = "mix"         -- mix: the output; dry: the TGs before the effects
record.target = "auto"        -- auto: a USB drive if plugged in, else the card; or "SD:", "USB:", "USB2:",
                             -- or a drive's name, "MYTAKES"
record.naming = "auto"        -- auto: recordings/NAME/SESSION/; basic: recordings/; custom: record.path/
record.path = "recordings"    -- (custom)
record.audio = true           -- the WAV file (false: only the MIDI file and the patch)
record.midi = "both"          -- the MIDI file: in (what came in), out (what each TG played), both, off
record.patch = true           -- the performance at the start, beside each WAV
record.save_on_stop = true    -- once: a stop saves at once
record.abort_on_panic = true  -- a MIDI panic stops a save
record.reserve_mb = -1        -- MB of memory left for the other synths' sounds (-1: a third)
```

- **once** records from a start until a stop, then saves (or until the memory is full).
- **loop** records all the time, and a save keeps the last `record.seconds`: for when
  something good happened and nobody pressed record. Each save empties the loop, so consecutive
  saves are consecutive pieces of the performance, with no overlap. If a save is stopped or
  fails, the loop waits, stopped, with what it holds: save it again, or start (which records
  over it).
- **Changing a setting:** all of these can be changed while MiniDexed runs. A new `source`,
  `midi` or `patch` applies from the next start. A new `mode`, `seconds` or `reserve_mb` empties
  the recorder, but if a save is running it waits until what is held is saved. A new `save` holds from the
  next recording: what is recorded now is still saved the old way.
- **How long there is room for:** a recording started with less than an hour's room says so ("Room: 6 min"), if the
  card or drive knows what it has free. If it ends for want of room, **Rec/Stop** says
  where ("Full at 6:29") until the next start, and Problems has it. Scripts: `room` and `cut` in `record.status()`.
- **dry** (`record.source`) records the TGs' mix before the effects (chorus, delay,
  reverb, EQ, compressor), at the master volume: to add effects later. The stereo
  output only (with 8 outputs there is no mix, and mono has no effects); a change
  applies from the next start.

#### The files

- **The files** are `0001.wav`, `0002.wav`, ... in a folder chosen by
  `record.naming`:
  - `auto`: `recordings/`, then the Pi's name, then the session's:
    `recordings/tiger/acre-ruby/`. The Pi's name is `unit.name`, or if that is empty its
    animal (one of 256, from its serial number). The session's name is two words drawn at
    random at each boot: each boot's recordings get a folder of their own, and each Pi's
    sessions sit together (a USB drive shared between Pis sorts itself).
  - `basic`: `recordings/`.
  - `custom`: `record.path` (subfolders allowed: `takes/live`).

  Each file's Broadcast WAV description names the Pi and the session too ("MiniDexed
  recording, mix, tiger, acre-ruby"), so a file copied out of its folder still says where
  it came from. **Record → Next file** shows the name without its extension, such as `0001`.
  The HDMI dashboard's **Configuration** panel shows the folder and file name.
  A file is never overwritten: numbering continues from the highest
  in the folder, and a script's name that is there already is refused. With `auto` it continues from the
  highest in *any* session's folder of this Pi, so recordings of several sessions can be copied into one
  folder. (They are counted in the background just after the start, or as a drive is plugged in. With thousands of sessions a recording
  started at once may take a number that another session has.)
- Each file is a **Broadcast WAV**: its header says where it starts, in samples since the
  Pi started. Most DAWs (Reaper, Pro Tools, Cubase, Logic, Audition) place such a file at
  that time when it is dropped in, so the pieces of a session line up by themselves, and
  any gap shows.
- **The MIDI** is saved beside each WAV, as a Standard MIDI File of the same name
  (`0001.mid`) covering the same stretch of time (in loop mode, what the WAV keeps).
  Time is in milliseconds from the WAV's first sample (SMPTE time, so there's no tempo map
  to line up). Drop both files into a DAW at the same point and each note sits on its
  sound, give or take a millisecond or two. `record.midi` chooses the tracks: `"both"` (the
  default), `"in"` (track 1 only), `"out"` (the TG tracks only) or `"off"` (no MIDI file).
  - **Track 1, "MIDI in"**: every message from every device, merged, exactly as it arrived,
    before scripts or routing changed anything. Each message keeps its own channel, and each
    device gets a port of its own (named at the start of the track). The MIDI clock and the
    other system messages aren't kept; SysEx is.
  - **Tracks 2 onwards, "TG 1", "TG 2", ...**: what each TG was actually given, after the
    routing and any scripts: notes moved, split, delayed or made up by a script are here as
    the TG played them. Each is on the TG's channel (its number if it listens to all
    channels or none). Each track has the notes, sustain, sostenuto and hold (CC 64, 66,
    69), the mod wheel (1), breath (2), foot (4), aftertouch, pitch bend, volume (7),
    expression (11), pan (10), All Notes Off (123) and All Sound Off (120). Other changes
    to the sound (a voice edit, the filter, the effects) aren't in it.
- **The patch** (`record.patch`) is saved beside each WAV too, as `0001.lua`: the
  performance as it was when recording started (in loop mode, when the loop last started
  again: the last save, or switching loop mode on). If you changed anything since, the
  performance as it is at the save is there too, as `0001-end.lua` (once in the background: as
  it is at the stop). Both are ordinary performance files: load one to play as it was.
- **No audio** (`record.audio = false`): a save writes only the MIDI file and the patch, at
  once, with no wait and no mute. Recording still uses its memory as usual (it sets the
  stretch of time a save keeps), but nothing large is written. The files are numbered as
  usual (`0007.mid`, `0007.lua`).

#### Start, stop and play back

Start, stop and save with the actions `record_toggle`, `record_start`, `record_stop`,
`record_save` and `record_abort` (on a button, a MIDI note or CC, a game pad: see
[Controls](#controls)), or from a script (`record.start()`, [Using Lua](using_lua.md#recording)). `record_toggle`, on one
button, stops, then saves what is held if that is not saved yet, then starts again: pressed once too often, it loses nothing.
`record_start` starts from empty, whatever is held.

Play a recording's MIDI file back with the action `play_recording` (the last one saved,
through the sound as it is now) or the console's `play FILE`: `play FILE patch record`
plays it through its own performance and records it again, to hear a take with a
changed sound, or record it without the noise of playing it live
([Using Lua: Playing a MIDI file](using_lua.md#playing-a-midi-file)).

#### While it saves

With `record.save = "stop"` **nothing is heard and no notes are played until the file is written.** The display
shows the save's progress, and the MIDI LED (`midi_led.pin`), if there is one, stays lit. On a card with 32 KB clusters a minute of stereo takes about
2 seconds as float, 1 as 16-bit. To play on instead, [record in the background](#recording-in-the-background).

A panic message (All Sound Off, All Notes Off, System
Reset) or `record_abort` stops a save; its file is removed, and the recording is kept
to save again. A reset forgets the recording.

If the power goes while a file is written, what was written until then is kept: the next
start repairs the file, and Problems says how long it is. Its MIDI file and patches are not there.

#### Memory and the card

**Memory:** stereo takes 23 MB a minute (float). A Pi 4 with 1 GB holds about 35
minutes, one with 2 GB about 40 more, as much as the free memory allows; `record.seconds`
is cut down to fit, and the log says so.

These are for a kernel with the DX7 alone. With [other synths](#other-synths) in it, as in the release, a third of the memory for large blocks is kept for their
samples and waves, so a recording holds about a third less. `record.reserve_mb` sets how many MB to keep instead: 0 gives the recorder all of it, and then a large soundfont may not fit.

**The card:** the release's image has 32 KB clusters. A card you formatted yourself with
small clusters (Windows' default for small cards is 4 KB or less; a 256 MB partition has
512 bytes) takes longer to save to: reserving the file's space is the slow part.
`sdfast=1` in `cmdline.txt` runs the card at 50 MHz instead of 25, if it says it can:
writes about 20% faster, reads twice as fast. It is off by default, since not every
card is reliable at it; if the Pi does not start with it, delete it from `cmdline.txt`
on a computer.

A WAV file holds at most 4 GB (about 3 hours of stereo float).

#### Record to a USB drive

A stick or a card reader, FAT32 or exFAT, can be used as soon as it is plugged in, and the Disk light of the HDMI screen comes on. The log says if it cannot be read
(unformatted, or NTFS).

- **With `record.target = "auto"`** (the default) recordings go to the first drive that is plugged in, else to the card.
- **To choose a drive by its name,** use **Record → Drive**, which has those plugged in and is remembered, or set `record.target = "MYTAKES"`. The name is the one your computer shows: 11
  characters at most, letters without accents, capitals or not. The port does not matter, and of two drives with one name the first is used. While that drive is not there, nothing is recorded to another in its place: the
  display says `No drive`.
- **By port:** the drives are `USB:`, `USB2:` and `USB3:`, and `record.target = "USB2:"` records to the second. Which is which goes by the port and the order they came in, so a name is better.
- **Don't pull a drive out while a file is being saved to
  it.** The save fails, and the recording is kept to save again. A drive that stops answering is
  given up after 5 seconds or so, and used again once it is taken out and put back.
- **Scripts** can read and write a drive too (`io.open("USB:/...")`), and learn of it with the hook point `storage.changed`.

#### Recording in the background

Set `record.save = "background"` or choose **Background** under
**Record → Saving**. That setting applies from the next recording.
You can keep playing while the file is written.

- **once:** the file is begun at the start and written as you play, so a recording is as long as the card has room:
  `record.seconds` is not used, nor is `save_on_stop`: a stop ends the file, and it is complete a moment later. A
  start in the middle of a recording ends that file and goes on in the next, without a gap.
- **loop:** a save writes the last `record.seconds` while the recording goes on. The next save begins where the last one
  ended, so that nothing is lost between them.
- A MIDI panic does not touch the recording. The MIDI file and the patch are written after the sound, in the moments that
  follow.
- **If the power goes,** the file has all but the last ten seconds at most. MiniDexed puts it right at its next start (or when the
  drive is plugged in again), and Problems says how much there is. Until then it may look longer than it is; what it says of
  its own length is right. If the card or the drive cannot be read then, MiniDexed tries again before the next recording there,
  and refuses that one until it is done: `recording-unfinished.txt`, at the card's or drive's root, says which file it is.
- **If the card is full,** the recording ends there, complete, with a little room left for its MIDI file. A file of
  4 GB (3 hours of stereo) is as long as a WAV file can be: the next one goes on with the next sample.
- **If the card is too slow,** 16 MB of memory bridge its pauses: 43 seconds in stereo. If that is not enough, the file ends, another
  begins, and Problems says so; after three of those the recording ends. **If it fails, or the drive is pulled out,** the recording ends,
  and Problems says what the file has. Pulling a drive out in the middle can hold the notes for a few seconds.
- **It needs** a Pi with more than one core (on a Pi 1 or Zero, `"stop"` is used). With the [card in RAM](#the-card-in-ram) it needs a
  USB drive, and a start without one is refused.

### Safety

What MiniDexed tells you when something is wrong, and what it does by itself to go on playing.

#### Problems

**Problems** are what MiniDexed left out or could not do: a setting, a performance
value, a CC map or control naming something that is not there, a MIDI learn entry,
a Scala file, a modulation route, a script that failed, or a sound device, USB or network that did not start (or a network
not connected after 30 s). Each is logged. They are kept to be seen without a serial console:

- once the start-up performance plays, the display shows how many there were and the
  first (often the cause of the rest), and the log is written to `minidexed.log` on the
  card;
- the **Problems** item, near the end of the top menu, shows the first and the latest 31,
  oldest first: turn to go through them, Select writes the log to the card again (as the
  `save_log` action does). With no problems it writes the log all the same: that on the card is otherwise the one of the last
  start that had some.

It is no problem if a performance names a voice bank that is not on the card, as long as the voice itself is in its file, as it is in nearly
all. It sounds as it was saved, and the log has a line on it.

Sound that came late (a click or a gap) and input that was lost are problems too, the first time;
after that they are lines in the log, at most one a minute.

#### Safe boots

After a crash or hang, the watchdog normally restarts the Pi. Give it
time to restart on its own so it can recover diagnostics. A problem that
repeats during startup can trigger a more restricted boot:

| After | The boot |
|---|---|
| 2 crashes | Safe mode (no user scripts or Lua files from the card), with the last good settings |
| 3, or the reset button held while powering on | That, with the network and the HDMI screen off, and USB started 30 s later |
| 4 or more | Every setting's default (network and screen off too), and no USB |

**What counts.** Each crash or hang counts, until a boot has run 10 minutes: then the count starts again. These count as half, so that it takes 4 of them for the first level:

- switching off within the first minute, or a supply that flickers. Once the Pi can tell a power cut from a
  reset (it has to have restarted by itself or from a menu once), switching off and on alone goes no further than the first level;
- a reset by a button on the Pi's RUN pin in the first 10 minutes, as it looks like a hang that left no trace;
- a restart on purpose (FTP, the `reboot` action) in the first 10 seconds, as a script
  that restarts the Pi as it loads would do it for ever. Later ones are not counted.

Switching off after the first minute never counts, and the next boot is a normal one. **An edit is always tried:** if `minidexed.lua`, `startup.lua` or a script was changed on a computer
since the last boot, the count starts again. If Lua cannot run at all (nothing plays then), the Pi restarts by itself
10 seconds later, and that boot counts.

**In a safe boot** the display says so, and why the last boot ended (also in the log and
Problems). Fix the cause (the setting, the
device, the script), then power the Pi off and on. A safe boot without the network restarts by itself
if nobody plays it or touches a control for its first 10 minutes, and the next boot is a normal one; not
if the reset button asked for it. Once you have played it, it stays until you switch it off.

**The last good settings:** once a boot has run 10 minutes, its settings are kept as `minidexed.last-good.lua` (after one minute, if there is none yet). The count is in
`data/boot.dat` on the card.

A restart waits while a recording or a performance is being
saved (5 minutes at most). Ask again for one at once.

What sets how the system recovers is in [Every setting](settings.md): the [`lua`](settings.md#lua) watchdogs, what a script may
use and what may be sent, the [`reset_button`](settings.md#reset_button), the LEDs, [`controls.guard`](settings.md#controls) and
[`debug`](settings.md#debug). Of some there is more to say:

- **The reset button** (`reset_button.pin`), held for 3 s, resets in safe mode (no user scripts). Held while powering on, the
  boot is a safe one (the second of [these](#safe-boots)). The pin is taken as a boot that ran a minute had it, and not if it was low then: a wire
  shorted to ground is no button held. `reset_button.unlock_hold` opens a [read-only card](#read-only-iron-and-lockdown).
- **The LEDs:** `fault_led.pin` lights after a Lua error and blinks in safe mode; `midi_led.pin` flashes on MIDI input. The
  [Pi's own LEDs](#the-pis-own-leds) do the same with nothing wired.
- **`lua.memory_limit`:** more than the default is taken from the memory for recordings (and a synth core's samples), which
  have all but 256 MB, or what is above 1 GB if that is more. If Lua cannot go on within its limit, it is reset.
- **`lua.late_note`:** a note that waits longer than this while Lua is busy is dropped rather than played late.
- **`lua.script_sysex`** covers the [values asked for and set by name](using_lua.md#asking-the-synth-over-midi) as well as scripts and
  performances. The full reset and reboot messages always work, from USB and serial.
- **New hardware:** `debug.walkthrough` tries each part with you, `debug.pinsafe` only looks, and `debug.demo` plays a scale
  ([Wiring](wiring.md)).

#### After a crash

After a crash or a hang the next boot writes `minidexed-crash.log` to the card: what went
wrong in the time before it (late sound, slow moments, errors, what was loaded), each with its time, and the end of the
log. Send it with a report of the crash. The one before it is `minidexed-crash-old.log`. If the card is
read-only, `blackbox last` on the console shows the same. It is kept in the Pi's memory, which a restart leaves and a
power cut does not: let the Pi restart by itself, which takes 2 to 15 seconds, and do not pull the plug. (Restarting with a
button on the Pi's RUN pins looks like a hang, and writes the file too.) If it says that the power was lost for a moment, the Pi did not crash:
use a stronger supply or a shorter, thicker cable.

#### The Pi's own LEDs

They need no wiring and no setting:

| | Green | Red |
|---|---|---|
| Starting | lit | lit |
| Ready | dark | dark |
| MIDI comes in | flashes | |
| A script or the Lua code fails | | blinks for 2 s (`fault_led.hold`) |
| Safe mode, or Lua has stopped | | blinks until that is over |

- **No lights is the normal state** of a Pi that nobody plays. Both lit for longer than a start takes: it did not start.
- **Which Pis have a red one** that can be switched: the A+, B+, 2, 3, 4 and 5, and the Compute Modules 4 and 5. The Zeros and
  the Pi 400 have one LED, which is the green one here; the first Pi 1s' red one is always lit. On a Pi 5 both are in one lamp.
- **The firmware's own signals** come before any of this: counted green blinks at power on mean that it found no kernel or no card.
- `midi_led.board = false` keeps the green one dark; `fault_led.board = false` leaves the red one lit, as a power light.
- LEDs of your own on GPIO pins (`midi_led.pin`, `fault_led.pin`) work as well as these, or in place of them.

### Read-only, iron and lockdown

For a stage, or any place where the power may go at any moment, the SD card can be locked, and what a
performance does not need can be left out:

```lua
boot.mode = "readonly"          -- or "iron", "lockdown", "headless-lockdown"; "normal" is the default
```

- **`readonly`: nothing writes to the SD card,** from power on to power off. The card's driver refuses, so no script,
  upload or fault can get round it, and a power cut cannot damage the card.
- **`iron`** is that, without FTP, live reload, scripts over MIDI, and USB devices plugged in later. And once the card's
  files are [in RAM](#the-card-in-ram), some seconds after the start, the card is not read any more either: it could be taken out.
  It obeys program changes, as `readonly` does: a stray one changes the sound. `midi.program_change = false` beside it stops that.
- **`lockdown`** is an instrument with its own controls and nothing else: it takes MIDI from the serial port and USB, its
  buttons and encoders, and shows its LCD or OLED.
- **`headless-lockdown`** is a box that turns MIDI into sound. It has no display, no controls and no menus, and starts none of
  what drives them.

| | `normal` | `readonly` | `iron` | `lockdown` | `headless-lockdown` |
|---|---|---|---|---|---|
| Notes, CCs, program changes, bend, pressure, RPNs and NRPNs, the MIDI clock: serial and USB | on | on | on | on | on |
| The SD card written <!-- card restore --> | on | off | off | off | off |
| The SD card in use after the start, not only its files in RAM ([below](#the-card-in-ram)) <!-- sdcard --> | on | on | off | off | off |
| FTP; scripts loaded as they are sent <!-- ftp live_reload --> | on | on | off | off | off |
| Scripts and performances over MIDI <!-- script_sysex --> | on | on | off | off | off |
| USB devices plugged in later <!-- usb_new --> | on | on | off | off | off |
| The network: Telnet, OSC, network MIDI and the rest; Bluetooth <!-- network --> | on | on | on | off | off |
| The HDMI screen, and sound there as well (`sound.also_hdmi`) <!-- screen --> | on | on | on | off | off |
| Scripts, `startup.lua`, Lua modules on the card <!-- scripts --> | on | on | on | off | off |
| SysEx, but for the reboot below <!-- sysex --> | on | on | on | off | off |
| USB drives, PC keyboards, game controllers, audio interfaces, all but MIDI <!-- usb_other --> | on | on | on | off | off |
| Recording <!-- record --> | on | on | on | off | off |
| The demo, and the look at the wiring at boot <!-- tryout --> | on | on | on | off | off |
| Buttons and encoders, and the reset button while running <!-- controls --> | on | on | on | on | off |
| The menus, and the CCs that work them (46 to 56) <!-- menus --> | on | on | on | on | off |
| The LCD or OLED <!-- display --> | on | on | on | on | off |
| The MIDI and fault LEDs <!-- leds --> | on | on | on | on | off |
| Commands on the serial console (`logdev=ttyS1`; its log goes on) <!-- console --> | on | on | on | on | off |

"On" is as your settings have it. "Off" is off whatever they say, or the board's: you can leave the rest of `minidexed.lua` as
it is, and change only the mode. It stays off while the mode runs: setting it from the console, a button or a checkpoint is refused.
The mode is `minidexed.lua`'s alone; one in a board's file is left out, with a word in Problems. The table is a file of data, [`src/lua/bootmodes.lua`](../src/lua/bootmodes.lua): a build of
your own can have other modes.

What you will notice:

- **In `readonly` the menus say at once what the card refuses:** Save, Delete, Store and Keep are marked "Read-only card" in their lists (on the HDMI screen, as they are chosen), and
  do not open. Venue EQ, the learnt CCs, Master Volume, PC Channel and Clock can be changed, and say "Till power off": the box starts as it was left before the card was locked. The same is said of a save in `iron` and `lockdown`, whose files are in RAM.
- **Any other save in `readonly`** (a button's, a script's) says "Not saved", and that the card is read-only. An upload over FTP is refused with the same
  reason. With the files in RAM (`boot.sdram`; always in `iron` and the lockdowns), a save works, and lasts until the power goes. What MiniDexed writes by itself (the log after a boot with problems, the last good
  settings) is left out without a word.
- **Recordings go to a USB drive.** Without one, you are told when a recording starts that there is no drive
  to save it to. It is kept in memory, and can be saved once a drive is plugged in (in iron, one that was there
  at the start).
- **MIDI learn works,** and forgets at power off. So do checkpoints, until a reset.
- **The HDMI dashboard** shows `read-only` or `iron` at SD in the Stats pane.
- **In the lockdowns,** the voices are those of the card's banks and performances: a program change picks them as ever, and
  no editor can send one. A performance that names scripts loads without them, and Problems says so.
- **HDMI as the only sound output** (`sound.device = "hdmi"`) still sounds in every mode.

**USB devices plugged in later:** those found in the first `boot.usb_settle` seconds (60) are known, by
their make and model. Those may be unplugged and come back, so a cable knocked loose does not
cost you the keyboard. Anything else plugged in after that is ignored. Plug in what you need, a USB
drive too, before you power on.

#### Try it first

On the console, `reboot lockdown 5` makes one boot of that mode, which ends by itself after 5 minutes: then
the Pi restarts as your settings have it. You cannot lock yourself out like that, and any restart before
then ends it too. Do so before you write a lockdown into the settings of a Pi that you reach only over the network.

#### Getting back

These reboot the Pi **with everything on and the card open, for that one boot**, whatever `boot.mode` says. The
next reboot, a crash or a power cut brings your `boot.mode` back. To change the mode for good, do one of
these, then edit `minidexed.lua`.

| From | How | Works in |
|---|---|---|
| MIDI (USB or serial; from the network only with `lua.script_sysex_network`) | `tools/lua-sysex.py reboot normal --port NAME`, or send `F0 7D 4D 44 0A 00 F7`. The lockdowns take this one SysEx message, and no other | every mode |
| The reset button (`reset_button.pin`), as you power on | Hold it down, then switch on: a safe boot, with the card open | every mode |
| The card, in a computer | Edit `minidexed.lua` | every mode |
| The reset button, while running | Hold it for 10 s (`reset_button.unlock_hold`; it makes a safe reset on the way, at 3 s). It does not matter if it is still down as the Pi restarts | all but `headless-lockdown` |
| The menus | **SD Card**, near the end of the top menu while the card is locked: turn to `Unlock? Yes`, then Select. A performance that was changed and not saved is first saved on a USB drive, in its bank *Before Unlock*; without a drive you are asked | all but `headless-lockdown` |
| A button or an encoder | Give it the action `reboot_normal`: `{ pin = 5, hold = "reboot_normal", hold_time = 10000 }` | all but `headless-lockdown` |
| The serial console | `reboot normal` | all but `headless-lockdown` |
| Telnet | `reboot normal` | `readonly`, `iron` |
| FTP | `SITE REBOOT NORMAL`, or `tools/deploy.py reboot normal` | `readonly` |

It works the other way too: `reboot iron`, or `reboot lockdown`, makes one boot of that mode without changing the settings.

**Before you rely on it,** make sure that one of these ways works on your Pi as it is set up. Telnet in
iron is on if you have it on: it is a way back, and anyone on that network can use it.

The first time a card is locked on a Pi, the Pi may reboot once by itself (twice, if the power goes just then). The request to unlock is kept in the Pi's
memory (RAM), not on the card, and this checks that it lives through a reboot. If it did not, the card is
left open with everything on, and the Problems menu says so.

### The card in RAM

```lua
boot.sdram = true
```

MiniDexed then reads the card's files into its memory soon after it has started, and from then on does not use the card at all. All
goes on as before: the menus, FTP, scripts, saves. But they work on the files in RAM, so voices and performances load faster, no pause of
the card can be felt, and nothing on the card can be damaged. You could even pull it out.

**What you save is lost at power off or a restart, unless you ask for a sync.** That writes all that has changed to the card, and lets go of the card again:

| From | How |
|---|---|
| The menus | **SD Card**, near the end of the top menu, which also says how much is not saved yet: turn to `Sync? Yes`, then Select |
| A button, a PC key, a game controller | the action `sync`: `{ pin = 5, hold = "sync" }` |
| The console, Telnet | `sync`; `sync state` says how much there is to write |
| FTP | `SITE SYNC`, or `tools/deploy.py sync` |
| A script | [`sdram.sync()`](using_lua.md#the-card-in-ram) |

- **From the menus, a button or the console, MiniDexed waits while it writes,** a second or so for a few performances: what sounds goes on, and the
  notes you play meanwhile come late. A sync over FTP does not hold the notes up.
- **A sync is whole or not at all.** If the power goes in the middle, the card is as before or as after it (the next start finishes the work). So
  start MiniDexed once before you put such a card in a computer.
- **Leave the card alone while MiniDexed runs from RAM.** What it can tell is below, but not everything: a file changed on a computer without its size, date or place changing is not seen.
- **If a sync that was cut cannot be finished** at the next start (the card fails, or is damaged), the card is read-only and Problems says so, until a later start finishes it. If it stays so, copy your files over FTP, check the card on a computer and delete `data/sync.dat`.
- **It has to be the same card, and unchanged.** If you wrote to it on a computer meanwhile, or another card is in, the sync is refused and nothing is
  written; what you saved is still in RAM. Fetch it over FTP, if you need it.
- **A new kernel sent over FTP needs a sync too,** or the restart does not find it. `tools/deploy.py kernel` and `try` do it.

**What is left out:** kernels, the Pi's boot firmware and `overlays/`, and recordings (`recordings/`, or `record.path`). They are in the listings, but
cannot be read; written anew, they can. The list is `LeaveOut` in [`sdram.lua`](../src/lua/sdram.lua): the
setting `modules = { sdram = { LeaveOut = { ... } } }` gives another, as patterns of Lua's.

**If it does not fit,** the card is used as ever, in every mode, and Problems says how much there is and how much memory for it. On a Pi with 1 GB that is some
490 MB, less what recording and samples have taken; a quarter stays free for those and for what you save.

**When:** a second or two after the start-up performance plays, while you play: 12 MB are there before the network is up, about 10 s after the start; 200 MB take some 20 s (reckoned, not measured). Until
it is done the card is in use, and a save goes to it (or is refused, if it is read-only).

**With `boot.mode`:** `normal` as above. In `readonly` files can be written in RAM, but never synced: the card stays as it is, byte for byte. `iron` and the lockdowns
always have it, whatever `boot.sdram` says. Recordings go to a USB drive in all of those. A [safe boot](#safety) uses the card itself.

### Changing settings while running

A setting can be changed without editing the file: from the serial console with
`set midi.program_change false`, or from a script with `config.set("reverb.size", 0.5)`
(a script's goes back when it is unloaded).
These apply at once:

- the effects (each one's section: `reverb`, `delay` and so on),
  `sound.master_volume`, `sound.effects_route` and `sound.compressor` (`sound.start_limit` is read as the Pi starts);
- `midi`, but not `midi.baud_rate` or `midi.headerless_sysex_voices` (read when the banks
  are listed, at boot);
- `tempo`, `tuning`, `controls`, `gamepad`, `midi_led`, `performance`, `record`
  and `modules`;
- `display.midi_activity`, `display.show_midi_edits` and `display.show_cc_edits`;
- which display there is: `display.segments`, `display.type`, `display.columns`, `display.rows`, `hd44780`, `ssd1306`
  and `st7789`. It starts again half a second after the last change, so a type and its
  pins can be set one by one. If it cannot be started, Problems says why;
- `screen.dashboard`, `screen.fps`, `screen.budget_us`, `screen.margin_x`,
  `screen.margin_y`, `screen.blank_after_ms`, `screen.theme` and `screen.panes`;
- `network.osc`, `network.osc_port` and `network.osc_reply_port`;
- `lua.always_load`, `lua.live_reload`, `lua.live_sync`, `lua.script_sysex` and `lua.script_sysex_network`;
- `engine.cpu_guard`, `debug.log` and `debug.midi_dump`.

The others (the sound device, the TG count, the SPI bus, the rest of the network, USB)
are read only at boot. `set` takes them, and says "not
applied", but it does not write the file: to change one, edit `SD:/minidexed.lua` and restart.

| On the console | Does |
|---|---|
| `set` | lists what was changed |
| `set PATH` | says what a setting is, and where that comes from: the default, the board, the settings file or a script |
| `set PATH VALUE` | changes it |
| `set PATH default` | goes back to the file's value |
| `set script.chance.piece 668` | sets a script's setting (`script.`, the script's name and the setting's). That is part of the performance, and saved with it |

A checkpoint (the action `checkpoint_save`) keeps the changed settings.

## Performances

A performance is a playable setup. It sets each TG's voice, MIDI input
and mix, and any effects that differ from the defaults in your settings.
Use **Performance → Load** and **Save** to work from the panel, or edit
a Lua or JSON performance file on the card.
[Save, organise and recall performances](performances.md)

### When a performance loads

The sound fades out for 20 ms (`performance.fade_ms`) and back
in, so there is no click.

**Echoes and reverb can go on into the next performance:** `performance.tails = true`, or *Performance → Echoes Go On*. Then only the notes
fade out, and what the delay and the reverb have of them rings on while the new one loads. They take over the new performance's effects: if
that has no reverb, or one of another type, the old reverb ends there; an echo goes on at the new time, level and feedback. Notes that are held
do not go on.

### Where they live

```
SD:/performance.lua                         the default (bank 1, number 1)
SD:/performance/001_My Bank/000002_Pad.lua  bank 1, performance 2, "Pad"
SD:/performance/002_Live/000001_Lead.lua    bank 2, performance 1
```

The numbers at the start of folder and file names are the bank and
performance numbers, each from 1 to 128. Keep each number unique within its list.
Banks on a [USB drive](performances.md#share-sounds-packs-and-usb-drives) come after the card's, from number 129 on.
Program changes on `performance.select_channel` can recall a performance.
[MIDI recall example](performances.md#recall-with-midi)

A performance may also be a `.json` file (`000003_Pad.json`): the patch editor's
format, [docs/editor_format.md](editor_format.md). It loads like any other, and
saving it writes JSON again. Performance → Save → Export JSON writes the current
performance to `SD:/export/BANK_NUMBER_NAME.json` for the editor; on the console,
`perf export PATH [TG]` writes it (or one TG), and `perf import PATH [TG]` applies
a file (into one TG, for a TG file) without changing the current performance's file.

**Names in a DAW:** the console's `ins` writes `SD:/export/MiniDexed.ins`, a list of the numbered voice banks, their voices and the
performances, as Cakewalk, REAPER and others read. Fetch it over FTP and load it for the track: the DAW then shows names
for banks and programs, and sends the right numbers. Write it again when the banks change.

**TGs of another performance:** Performance → Take TGs builds a performance from the parts of others. *From* is the
performance (press and turn for another bank); it is only looked into, not loaded. *TG* is which of its TGs, shown
by the voice's name, or All, each to the same number here. *To* is the TG here, and *Take* does it. The TG
plays the other's voice, with its volume, pan, filter, key range and all its other settings, on the MIDI channel and device it had here
(the other's, if it was off). The other TGs play on, and the effects, the modulation and the tempo stay
as they are. Undo takes it back. On the console, `perf take 5 2>1 3` takes TG 2 of performance 5 into TG 1, and TG 3 into TG 3.

### The format

```lua
return {
  tg = {
    { bank = 1, voice = 1, channel = 1, volume = 100, pan = 40 },    -- TG 1
    { bank = 1, voice = 5, channel = 1, volume = 90, pan = 88,       -- TG 2
      detune = 7, note_low = 60 },                                   -- upper half only
    { channel = "off" },                                             -- TG 3
  },
  effects = {                                                        -- optional
    reverb = { size = 0.8, dattorro = { predelay = 12 } },
    delay = { level = 0.3, time_left = 250 },
  },
}
```

Anything left out has its default. An effect setting left out is as the settings file
has it (see [Effects](#effects)). Saving writes the effect settings that differ from the
settings file's or from the built-in defaults: where `minidexed.lua` has `reverb.size = 0.9`, a performance saved
with it says so, sounds the same on another Pi, and stays at 0.9 if you change the setting later.
A TG's `compressor = true` or `false`, as earlier versions wrote it,
loads as `compressor = { enabled = ... }`. A name that isn't a setting, a
performance's section or a voice's field is ignored, and said (in the Problems menu), so
that a slip of the keyboard shows. A save keeps it as it was, for the version or the script
that knows it, and a value past its range too, until you set it. [`src/lua/perffile.lua`](../src/lua/perffile.lua) (`tg_schema`) lists every field
with its range. The useful ones:

| Field | Meaning |
|---|---|
| `synth`, `core` | Which synth the TG plays, and what is that synth's own ([Other synths](#other-synths)). Left out: a DX7 |
| `bank`, `voice` | Voice bank (1-16384, as the bank's file is numbered) and voice (1-32). A bank that isn't on the card: bank 1 is used, and it is said in the Problems menu |
| `channel` | 1-16, `"omni"` or `"off"`. Changed while keys or pedals hold notes (also by Omni Off, CC 124): those notes end |
| `device` | The MIDI inputs the TG plays from: `"umidi1"`, or a list such as `"umidi1,ttyS1"`. Not set: any input. TG menu: Device. |
| `volume`, `pan`, `detune`, `cutoff`, `resonance`, `reverb_send` | Mix and tone. `pan` is 0 (left) to 127 (right), 64 the centre. `detune` is -99 to 99: a step is 2 cents on the DX7 (99 is all but two semitones), 1 on the other synths. |
| `overdrive` | 0-60 dB of gain into a warm, tube-like saturation ([The TG's overdrive](#the-tgs-overdrive)). 0 (the default) is off. TG menu: Overdrive. |
| `tuning` | The TG's own scale ([Microtuning](#microtuning)). TG menu: Scale. |
| `filter = { mode = "ladder", drive = 30, poles = 4 }` | The TG's filter, after `cutoff` and `resonance` (0-99) ([The TG's filter](#the-tgs-filter)). TG menu: Filter. |
| `delay_send` | 0-99: how much of the TG goes to the delay (default 50) |
| `compressor = { enabled = true, threshold = -20, ratio = 5, attack = 5, release = 200, pre_gain = 0 }` | The TG's compressor (these are the defaults): on or off; the threshold in dBFS (-60 to 0); the ratio (1-20, 1 is none); the attack (1-1000 ms) and release (10-5000 ms); a gain before it in dB (-24 to 24). The master compressor (see [Effects](#effects)) has the same settings. TG menu: Compressor. |
| `note_low`, `note_high`, `note_shift` | Keyboard split and transpose |
| `note_filter = { every = 2, offset = 1 }` | Play only every Nth note (here the odd ones) |
| `velocity_low`, `velocity_high` | 1-127: the TG plays only notes struck within this range (the velocity as played, before the response curve). Velocity layers: two TGs on one channel, one `velocity_high = 99` and the other `velocity_low = 100`. TG menu: Note Limits → Vel Low, Vel High. |
| `note_fade = { width = 12 }`, `velocity_fade = { width = 30 }` | The key range and the velocity range fade at their edges, so that layers cross over ([Soft layers](#soft-layers)) |
| `delay_ms` | 0-200: the TG sounds this many ms late, to layer it behind another or as a slapback. Decimals are allowed (`0.5`), to the nearest sample. TG menu: Output Delay, in steps of 0.1 ms below 1 ms, 1 ms up to 20, then 5 ms. A change while the TG plays crossfades over about 10 ms. |
| `polyphony` | 1-64: the most notes the TG plays at once (a pad 32, a bass 4); 0 (the default): `engine.polyphony` |
| `phase` | Where each note's oscillators start. `"random"` (the default): at a random phase, so that every note sounds alike however many came before; a voice with oscillator key sync on starts at zero, as its own setting says. `"sync"`: at zero, as with key sync, whatever the voice has. Give `"sync"` to the TGs of a unison (several TGs playing one voice, detuned) to have them start each note in phase: a fat attack, then the detune's beating. TG menu: Phase. |
| `mod_wheel = { range = 99, pitch = true, amplitude = false, eg_bias = false }` | How far the wheel goes (0-99), and which of the three it moves. `foot_control`, `breath_control` and `aftertouch` have the same fields, and move nothing until you say so. TG menu: Modulation. |
| `pitch_bend = { range = 12, step = 1 }` | The bend's range in semitones (0-12). `step` 0 bends smoothly; 1-12 bends in steps of that many semitones, up to the range (range 12, step 1: a chromatic run to the octave). The wheel's travel is shared out evenly between the steps, so a wheel that sends only 7 bits reaches the top one too. |
| `portamento = { time = 40, mode = "fingered", glissando = false }` | A glide from the last note, when `time` (0-99) is above 0. In mono, `"fingered"` glides only when a key is still held (legato) and `"full_time"` always; not in mono, it always glides. In mono it glides back too, when the upper key is let go. `glissando`: in semitone steps. CC 65 (`portamento.switch`) turns it off and on while playing; Reset All Controllers turns it on again. |
| `mono = true` | One note at a time. Of several keys held the DX7 plays the highest, the other synths the last one struck: `mono_priority` has it otherwise. |
| `drone = true` | The notes played go on, the keys up, until they are played again ([a drone](playing_together.md#a-drone)). TG menu: Drone. |
| `mono_priority = "last"` | In mono, which of several keys held sounds: `"last"` (struck), `"highest"`, `"lowest"`, or `"synth"` (the default): as the synth has it. As that key is let go, the next by the same rule sounds. |
| `response = { velocity = "soft", aftertouch = { { 0, 0 }, { 100, 127 } } }` | How the TG responds to velocity, `mod_wheel`, `foot_control`, `breath_control` and `aftertouch` (see [Response curves](#response-curves)). TG menu: Response. |
| `voice_data` | A full voice: a voice table (see [Voices as tables](#voices-as-tables)), or 156 bytes in hex (as older versions and [`ini2lua.py`](../tools/ini2lua.py) write). It overrides `bank`/`voice`, so edits are kept. A save writes each TG's voice as a voice table, with only what differs from INIT VOICE and one line per operator, so it can be read and changed in a text editor. |
| `ops = { [2] = { wave = "odd", amount = 40 }, [4] = { eg_shift = 24 } }` | The operators' waves and TX81Z features, for the operators that have them, by operator (1-6). Applied after the voice, whether from `bank`/`voice` or `voice_data`. Left out (or empty), the voice keeps its own: a bank voice its sidecar's, a `voice_data` voice none. The fields are as a voice table's operator (see [Operator waves](#operator-waves)). |
| `ops_on` | The operators that play: 63 (the default) all, else a bit each as the DX7 has them (32 OP1, 16 OP2, 8 OP3, 4 OP4, 2 OP5, 1 OP6). Applied after the voice. A voice table's `on = false` fields set it, and a save writes it there: an operator turned off in the menu stays off. |
| `midi_thru = { from = "umidi1", to = "ttyS1" }` | This performance's thru route (`{ from = "off" }`: none, where the settings have one) |
| `tempo = 96`, `time_signature = "3/4"` | This performance's tempo and time signature (see [Tempo](#tempo-and-midi-clock)) |
| `name` | What it is called, where its file's name does not say so: the start-up performance |
| `load_scripts = "arpeggio autochord"` | The scripts this performance needs, by name, apart by spaces. Each is loaded with the performance, from `SD:/lua/library/` (else `SD:/lua/scripts/`), and unloaded when the next performance doesn't name it; a script that was loaded already (at boot, say) is left alone. A script that is missing or fails is reported, and the performance plays without it. The console's `perf scripts NAME...` sets it for the current performance (`perf scripts -` clears it), and a save keeps it. See [Using Lua](using_lua.md#scripts-a-performance-needs). |
| `gamepad = { a = "note:48" }` | This performance's game controller bindings, over the settings' (see [Game controllers](#game-controllers)) |
| `mod = { lfos = { ... }, egs = { ... }, macros = { ... }, routes = { ... } }` | This performance's modulation: LFOs, envelopes, macros and controllers moving the cutoff, the volume, an effect... (see [Modulation](#modulation)) |

#### The TG's overdrive

`overdrive` is gain, before the TG's volume and filter, into a saturation. The level is made up again, so it changes the tone more than the loudness:
soft voices still come up, and loud chords come down.

| dB | Sounds |
|---|---|
| 0 | as it was, untouched |
| about 10 | warm on the loud notes |
| 20 | well overdriven |
| 40 | fuzz. Past that loud notes hardly change, and soft ones, tails and releases come up to meet them (with some grit in the last of a tail) |

It is one for the whole TG: the notes of a chord growl against each other, as through a guitar amplifier. Volume and expression (CC 7 and 11)
don't change the drive; velocity does. [Other synths](#other-synths) have it too, after their own filters.

#### The TG's filter

The filter is one for the whole TG, not one for each note. `cutoff` and `resonance` work alike in each `mode`, so a TG sounds much
the same when its mode changes:

| `mode` | |
|---|---|
| `"classic"` (the default) | the filter as it always was: a 4-pole lowpass. At cutoff 99 there is no filter at all, whatever the resonance, and it costs nothing; the other modes still colour the sound there |
| `"svf"` | a 2-pole state-variable filter whose resonance is held back as its level rises |
| `"ladder"` | four 1-pole lowpasses with a saturator in the resonance loop |

- **`drive`** (0-99): in `svf`, how much the level tames the resonance; in `ladder`, how hard the input saturates, louder and grittier. At 0 both are linear, but for the self-oscillation below.
- **`output`** (`svf`): `"lowpass"` (the default), `"bandpass"`, `"highpass"` or `"notch"`.
- **`poles`** (`ladder`): 4 (the default, -24 dB an octave), 3, 2 or 1 (-6).
- In `svf` and `ladder` the top few steps of resonance (about 97-99) self-oscillate, at a level held by the filter. These two cost a little more than `classic`.

## Sound in a performance

A performance can carry its whole sound as data: its voices, the operators' waves, how
each TG responds to touch, and what moves while it plays. None of this needs a script.
The start-up performance, `performance.lua` on the card, uses all of it as a worked
example.

### Voices as tables

A TG's `voice_data` can be the voice itself, as a table. Anything left out is INIT
VOICE's. A value out of range is a problem (see [Safety](#safety)), and the TG plays its
bank's voice instead (a save then keeps the voice as the file has it, unless you change it or choose another). Saving a
performance writes each voice this way: only what differs from INIT VOICE, one line per
operator.

```lua
voice_data = { name = "BELL", algorithm = 5, feedback = 6,
  lfo = { speed = 30, delay = 40, pitch_depth = 3, wave = "sine" },
  ops = {
    { level = 99, rates = { 95, 29, 20, 50 }, levels = { 99, 95, 0, 0 } },   -- OP1
    { level = 80, coarse = 3, fine = 50, detune = -3 },                       -- OP2
    { on = false },                                                           -- OP3
  } },
```

| Field | Values |
|---|---|
| `name` | up to 10 characters |
| `algorithm` | 1-32, or 33-128: a script's ([Algorithms of your own](using_lua.md#algorithms-of-your-own)) |
| `feedback` | 0-7 |
| `osc_sync` | `true` or `false` |
| `transpose` | -24 to 24 semitones (0: C3) |
| `pitch_mod_sens` | 0-7 |
| `lfo` | `speed`, `delay`, `pitch_depth`, `amp_depth` (0-99), `sync` (`true`/`false`), `wave` (`triangle`, `saw_down`, `saw_up`, `square`, `sine`, `sample_hold`) |
| `pitch_eg` | `rates` and `levels`, four of each (0-99) |
| `random_pitch`, `pitch_eg_range`, `pitch_eg_velocity` | see [Beyond the DX7](#beyond-the-dx7) |
| `ops` | OP1 to OP6, in that order (the DX7's screens count from OP6) |

Each operator:

| Field | Values |
|---|---|
| `rates`, `levels` | the envelope: four of each, 0-99 |
| `level` | output level, 0-99 |
| `mode` | `"ratio"` or `"fixed"` |
| `coarse`, `fine` | 0-31, 0-99 |
| `detune` | -7 to 7 |
| `breakpoint` | 0-99 (39 is C3) |
| `left_depth`, `right_depth` | 0-99 |
| `left_curve`, `right_curve` | `"-lin"`, `"-exp"`, `"+exp"`, `"+lin"` |
| `rate_scaling` | 0-7 |
| `amp_mod_sens` | 0-3 |
| `velocity_sens` | 0-7 |
| `on` | `false` silences the operator (in a performance: kept as `ops_on`) |
| `wave` and its parameters, `amount_velocity`, `tx81z`, `eg_shift` | see [Operator waves](#operator-waves) |
| `key_curve` | see [Beyond the DX7](#beyond-the-dx7) |

Being Lua, a file may also name a voice once and use it on several TGs (`local bell =
{ ... }` before `return`, then `voice_data = bell`), as the start-up performance does.

### Operator waves

Each operator can play a wave other than the DX7's sine, and can use some of the
TX81Z's operator features. These are kept beside the DX7 voice, not in it, so a voice
without them is still a plain DX7 voice. In a voice table they are fields of the
operator (`{ level = 90, wave = "odd", amount = 40 }`); with a bank voice, a TG's `ops`
gives them (see [The format](#the-format)). The Edit Voice menu has them on each
operator's page.

| Waves | What they are | Parameters |
|---|---|---|
| `W1`-`W8` | The TX81Z's eight waves: W1 is the sine, the others are shaped from it (squared, half-silent, at twice the rate) | none |
| `even`, `odd`, `rich` | The sine plus some 2nd harmonic, 3rd harmonic, or both | `amount` 0-99 (0: the sine) |
| `noise` | The sine turned into a band of noise around the operator's frequency: a breathy whistle when narrow, a hiss when wide. Each note's noise is its own | `amount` 0-99 (0: the sine, 99: the noise band alone), `width` 0-99 (a band about 4% of the frequency wide at 0, doubling every 9) |
| `all`, `odds`, `evens` | A series of harmonics, each `slope` less than the last, up to harmonic `count` | `slope` 0-99, `count` 1-16 |
| `res` | Harmonics in a bell around `centre`, `width` tenths of a harmonic wide | `centre` 1-16, `width` 1-99 |
| `czsaw`, `czsquare`, `czpulse`, `czdouble` | Morph waves, in the spirit of the CZ-101's: from the sine to a saw, a square, a quarter-duty pulse or a double sine (harmonics 1 and 2) as `amount` rises. Route an envelope, an LFO or the mod wheel to `opN.amount` for the CZ's sweeps | `amount` 0-99 (the mix: 0 the sine, 99 the shape), `count` 1-16 (the shape's harmonics; not `czdouble`) |
| `pdsaw`, `pdsquare`, `pdpulse`, `pddouble`, `pdsawpulse` | Phase distortion, as the CZ-101 does it: from the sine through 7 steps to the shape as `amount` rises, the high harmonics coming in last, like a filter opening on that operator alone | `amount` 0-99, `count` 1-16 (the harmonics kept: fewer for high notes) |
| `wsodd`, `wseven`, `wstilt` | The sine driven harder and harder into a curve: odd harmonics (hollow, then square), even ones beside the fundamental, or all of them | `amount` 0-99, `count` 1-16 |
| `wtscan` | The sine with one overtone, which climbs from the 2nd harmonic to the 8th | `amount` 0-99 |

The other fields of an operator:

| Field | Values |
|---|---|
| `amount_velocity` | 0-7: how much less a blend's, a morph's or the noise's amount is for softer notes |
| `tx81z` | `{ mode = "ratio", coarse = 9 }` (0-63: the TX81Z's ratios), or `{ mode = "fixed", coarse = 8, fine = 2, range = 3 }` (`fine` 0-15, `range` 0-7): the TX81Z's frequencies in place of the DX7's; `{ mode = "dx7" }`: the DX7's, as with no `tx81z` |
| `eg_shift` | 48, 24 or 12: the envelope kept within its top 48, 24 or 12 dB |

The msfa engine (the default) plays every wave. The mki and opl engines play W1-W8, and
the others as a sine.

On a carrier, `noise` gives a pitched noise band (breath, wind, a bowed or blown edge)
or, wide, a plain hiss. At a smaller amount the sine stays under it, as breath under a
flute. On a modulator it roughens what it modulates. With a TX81Z fixed frequency the
band stays where it is whatever the key, for cymbals, hats and surf.

Each table wave (`all`, `odds`, `evens`, `res`) at each setting of its parameters takes
one of the engine's 64 table slots, a `cz` wave two and a `pd`, `ws` or `wt` wave eight, the
sine being one for all of them (a morph's `amount` takes none: moving
it is free); operators with the same wave and settings share them. When every slot is
playing, a new one plays the sine, or a morph those of its steps there are, and the log says so.

A blend's, a morph's or the noise's amount can move while you play: the modulation
targets `op1.amount` to `op6.amount` ([Modulation](#modulation)) move it up or down from the voice's own.
A morph's mix glides there across each block, so a sweep doesn't step.

A CZ-style sweep: a saw that opens as each note starts and closes as it is held, from
the TG's envelope 1 (an envelope moves the whole TG):

```lua
-- in a voice table
ops = { { level = 99, wave = "pdsaw", amount = 0, count = 16 }, ... }
-- in the performance
mod = {
  egs = { { rates = { 80, 40, 30, 60 }, levels = { 99, 30, 30, 0 } } },
  routes = { { source = "eg1", target = "op1.amount", depth = 99, tg = 1 } },
}
```

### Beyond the DX7

Some features of the DX7's successors, kept with the waves (not in the DX7 voice, so
a DX7 file loses them):

| Field | Where | Values |
|---|---|---|
| `random_pitch` | the voice | 0-7: each note detuned at random by up to 1.2 cents × the value, either way (the TX802's) |
| `pitch_eg_range` | the voice | 8 (the DX7's), 2, 1 or 0.5: the octaves the pitch EG spans, for finer pitch envelopes (the DX7II's) |
| `pitch_eg_velocity` | the voice | `true`: the pitch EG's depth in proportion to velocity (the DX7II's) |
| `key_curve` | an operator | 1-16: the operator's level across the keys follows key curve N, in place of its break point and depths (the DX7II's fractional scaling); 0: the DX7's |

A key curve is set by a script, for every TG at once: `synth.key_curve(n, spec)` with
`spec` a function of the note (0-127), a list of `{ note, offset }` points (straight
between them, the ends held), or 128 numbers. An offset is in the DX7's level-scaling
steps, -127 to 127 (negative: quieter; 8 steps are about 6 dB):

```lua
-- SD:/lua/scripts/curves.lua: curve 1 falls 6 dB an octave above C3
local synth = require "synth"
synth.key_curve(1, { { 60, 0 }, { 120, -40 } })
```

A curve no script has set is flat (no scaling). The Edit Voice menu has Random Pitch,
PEG Range and PEG Vel Sw on the voice's page and Key Curve on each operator's; the patch
editor has them too (its curves are always flat: it doesn't run scripts).

### Soft layers

Two TGs on one channel that split the keyboard change over from one key to the next. With a
fade they go over into each other. The same goes for velocity layers.

```lua
{ voice = 11, channel = 1, note_high = 59, note_fade = { width = 12 } },
{ voice = 1, channel = 1, note_low = 60, note_fade = { width = 12 } },
```

- **`width`** is how many keys (0-64) or velocities (0-127) the fade covers. 0, the default,
  is no fade. **The limit is the middle of the fade:** here each TG is a little softer at the
  split, the first is gone 6 keys above it, and the second 6 keys below. So a split stays where
  it is, and the width alone makes it soft.
- **`curve`** is the shape:

  | `curve` | |
  |---|---|
  | `"equal_power"` (the default) | two different sounds are together as loud as either alone |
  | `"linear"`, `"s-curve"` | the same for two that are alike (one voice, in phase); a little quieter in the middle for different ones. The s-curve starts and ends more gently |
  | `"exponential"` | even steps in dB: the TG comes in late, for a layer added on top rather than a crossfade |

- A limit at the end of the keyboard (`note_low = 0`, `note_high = 127`) does not fade, nor does
  a velocity limit of 1 or 127.
- The velocity is the one played, before the response curve. A note faded to nothing takes no
  voice. Each note keeps the level it started with; poly aftertouch moves it from there.
- In the fade both TGs play the note, so it takes two voices.

TG menu: Note Limits → Fade, Fade Curve, Vel Fade, Vel Curve. The patch editor has them under Keys. Scripts
can give a TG any shape they like ([Using Lua](using_lua.md#layers-of-your-own)).

### Response curves

A TG's `response` table sets how it responds to velocity and to each controller
(`mod_wheel`, `foot_control`, `breath_control`, `aftertouch`). Each value (0-127) goes
through the curve before the TG uses it:

```lua
response = {
  velocity = "soft",                                          -- light touch plays louder
  breath_control = { { 0, 0 }, { 20, 0 }, { 127, 127 } },     -- a dead zone
  mod_wheel = { { 0, 0 }, { 64, 100 }, { 127, 127 }, interp = "cubic" },
  aftertouch = { power = 2.5 },
},
```

| Value | The curve |
|---|---|
| `"linear"` | none (the default) |
| `"soft"`, `"hard"`, `"s-curve"` | more at the low end, more at the high end, or both ends flattened |
| `{ { x, y }, ... }` | points from 0-127 to 0-127, joined by straight lines; `interp = "cubic"` for a smooth curve, `"step"` for steps |
| `{ power = g }` | the value to the power g (above 1: more at the high end) |

The TG menu's Response steps through the named curves; a table shows as Custom.

### Modulation

A performance's `mod` table holds its LFOs, envelopes, macros and routes. A route moves a
target by what a source gives: an LFO, an envelope, a macro, a controller, the velocity, how
loud a TG is. The patch editor's [live page](patch_editor.md#the-live-page) edits it as it plays. Each target's value is its
setting plus what every route to it adds. The sources are looked at every 5 ms, one value for the
whole TG; most targets glide from one to the next at audio rate, so they do not step. That is fine for an LFO or
an envelope, but too slow for one sound to modulate another: for that there are the DX7's operators.
([Most of the other synths](#what-moves-each-note) can move each note by itself as well.)

```lua
mod = {
  lfos = {
    { shape = "triangle", beats = 2 },          -- lfo1: a cycle every 2 beats (tempo)
    { shape = "sine", rate = 5 },               -- lfo2: 5 Hz
  },
  routes = {
    { source = "lfo1", target = "cutoff", depth = 30, tg = 1 },     -- +-30 of 0-99
    { source = "mod_wheel", target = "detune", depth = 20 },        -- 40 cents on the DX7, every TG
    { source = "aftertouch", target = "volume", depth = -50, tg = { 2, 3 } },
    { source = "poly_aftertouch", target = "cutoff", depth = 40, tg = 1 },  -- the hardest-pressed key
    { source = "cc74", target = "delay.level", depth = 0.5, channel = 2 },
    { source = "cc85", target = "dattorro.freeze", depth = 1 },     -- a pedal holds the reverb's tail
    { source = "lfo2", target = "tg1.op2.level", depth = 10 },      -- a voice parameter
    { source = "mod_wheel", target = "voice.lfo.speed", depth = 30, tg = 1 },   -- the voice's own LFO, faster
    { source = "lfo2", by = "mod_wheel", target = "pitch_bend", depth = 0.1 },  -- vibrato, by the wheel
    { source = "macro1", target = "cutoff", depth = 50 },
    { source = "macro1", target = "reverb.level", depth = 0.3 },
    { source = "tg1_level", target = "tg2.volume", depth = -60 },   -- TG 1 ducks TG 2
  },
  macros = { { name = "Open", value = 20 } },
},
```

| Field | Meaning |
|---|---|
| `source` | `mod_wheel`, `breath_control`, `foot_control`, `expression`, `cc0`-`cc119`, `aftertouch`, `poly_aftertouch`, `velocity`, `note`, `eg1`-`eg8` (0 to 1); `pitch_bend`, `lfo1`-`lfo8` (-1 to 1); `macro1`-`macro8`, `tg1_level`, `tg2_level`, ... (0 to 1); a script's source by name |
| `by` | a second source (any of the above), which scales the depth: at 0 the route does nothing, at 1 all of it |
| `target` | [what moves](#what-can-be-moved); `"tg2.cutoff"` names the TG |
| `depth` | how far the source at 1 moves the target, in the target's own units (negative: the other way) |
| `tg` | a TG, a list of TGs, or left out: every TG (unless the target's name gives one) |
| `channel` | only the controllers or notes on this channel (1-16), for `source` and `by` |
| LFO | `shape`: `sine`, `triangle`, `saw`, `square`, `random` (a new value each cycle) or `smooth` (a new value each cycle, glided to: a slow drift); `rate` in Hz, or `beats` a cycle; `phase` 0-1; `key_sync = true`: every note on starts it again (a `channel`, 1-16: that channel's notes only) |
| Envelope | `rates` and `levels`: four each, 0-99, as a voice's EGs have them; `trigger`: `"single"` (the default) or `"multi"`; `channel`: only that channel's notes |

#### Macros

Macros (`macros`, the sources `macro1`-`macro8`) are eight controls of the performance's own, 0-127.
One macro can move any number of things, each by its own depth. They are in Performance → Macros,
by the names the performance gives them (16 characters), and saved with it as they are. `macro1` is a target
too: put a knob on it with `midi.cc[20] = "macro1"` or MIDI learn, and the same knob is the right one
in every performance. A [controller file](#controller-files) puts knobs 1 to 8 on them by itself.

**A performance that has no macros of its own** (no route of its own is from one) has these five, the same in every one,
whichever synths it plays. At 0 the sound is as it was, and turning one up only adds:

| Macro | Does |
|---|---|
| 1 Brighter | the target `brighter` of every TG: on the DX7 more of the operators that modulate; on the other synths a higher cutoff if the voice has a lowpass, and the top of the sound lifted, as loud as it was |
| 2 Longer | the target `longer`: the notes ring on after the keys |
| 3 Reverb | more of each TG into the reverb, and more reverb |
| 4 Echo | the delay, from none |
| 5 Darker | a lower cutoff on every TG |

Their values are saved with the performance. As soon as a performance has a route of its own from a macro, the macros are its own, and these are gone from it.

#### Levels and envelopes

**A TG's level** (`tg1_level` and so on) is how loud the TG is before its volume: about 0.5 for a loud note,
1 for a loud chord or more. It follows the sound up within `level_attack` ms (5) and down within
`level_release` ms (150), which are fields of `mod` beside `routes`, 0 to 5000. A route from one TG's
level to another's volume, with a negative depth, makes room for the first as it plays.

**Envelopes** (`egs`, the sources `eg1`-`eg8`) are four-stage envelopes started by the
notes, like a DX7II's pan EG. An envelope rests at its level 4. A note starts it
towards level 1, then level 2, then level 3, where it stays while keys are held; when
the last key is let go it goes back to level 4. Each stage starts from where the last
one left off. A rate gives the time a whole sweep (0 to 99) takes: 40 s at rate 0,
halved every 9, so about 0.9 s at 50 and 20 ms at 99; a shorter step takes its share
of that. With `trigger = "single"` a note starts the envelope only when no key was
held, so legato notes play on through it; `"multi"` starts it again at every note.
Its value is the level divided by 99. An envelope moves the whole TG: all its notes
together, not each note its own way.

The DX7II's pan modulation, for TG 1, with the TG's `pan = 0` so that 0 is left and 1
right:

```lua
mod = {
  egs = { { rates = { 60, 40, 30, 50 }, levels = { 99, 20, 50, 50 } } },  -- right, swing left, centre
  routes = { { source = "eg1", target = "pan", depth = 127, tg = 1 } },
},
```

The DX7II's other pan sources are already sources here: route `lfo1`, `velocity` or
`note` (the key) to `pan` instead, with the depth as the pan range.

#### What can be moved

What can be moved is a *target*. Targets have the same names everywhere: in a route, the CC map (`midi.cc`), MIDI learn, a controller file, an action (`set:`) and
OSC. A route moves the target around its setting; the others set it.

- **Per TG**, in the units a performance file has: `cutoff`, `resonance`, `filter.drive`,
  `overdrive` (0-60 dB),
  `reverb_send`, `delay_send` (0-99), `volume`, `pan` (0-127), `detune` (cents; steps of 2 on the DX7),
  `portamento.time`, `pitch_bend.range`, `mod_wheel.range` and the other
  numeric TG settings but `polyphony`; `pitch_bend` (the wheel, -1 to 1); `op1.amount` to `op6.amount`
  (a wave's amount moved from the voice's own, -99 to 99); `op1.gain` to `op6.gain`
  (an operator's level, -99 to 99 steps of 0.75 dB: a tremolo or a fade of one
  operator, a carrier's loudness or a modulator's brightness); `op1.pitch` to `op6.pitch` (an operator's
  pitch, -48 to 48 semitones added to its own, smoothly where `op1.coarse` and `op1.fine` go in steps: a
  modulator bent away from its ratio and back). These move at audio rate, but for the notes'
  (`note_shift`, `note_low`, `velocity_high`, ...), which are for the next note.
- **A voice parameter** (`"op3.level"`, `"voice.feedback"`; not `"op3.wave"`): on the DX7 it is
  moved every 5 ms in its own steps, so use it for slow movement. On the DX7 the notes held go on
  through it, each envelope from where it is, and an operator's level is heard at once.
- **Global:** `master_volume` (0-127), and any effect parameter by its path, in its own
  units: `"reverb.level"`, `"eq.low_gain"` (dB), `"dattorro.predelay"` (ms); the master
  compressor's as `"master.compressor.threshold"` (`"compressor.threshold"` is a TG's).
- **What every synth has under one name,** whichever of its parameters that is: `brighter` and `longer` (0-99, added to the voice's own and never saved), as the macros have them.
- **The matrix itself:** `mod.lfo1.rate` (Hz, 0.01 to 50), so that an LFO speeds up by the wheel. One that goes by
  the beat leaves it while a route moves its rate, and is with it again after. `mod.route2.depth` is the depth of the second route in the list,
  in that route's units: with a depth of 0 there, the wheel and the aftertouch can each open it.
- **A script's setting** that is a number: `"script.arpeggio.gate"`. The script plays by it as it is moved; its
  menu shows, and a save keeps, what was set.

**Not for a route:** the venue EQ (`venue_eq.low_gain`) and `tempo`, the tempo that plays in beats a
minute. A knob can have them: `midi.cc[21] = "tempo"`. It moves a performance's own tempo too, where `tempo.bpm` is only for
those that have none.

**An example:** an LFO that the wheel speeds up, and a vibrato that the wheel and the aftertouch both open:

```lua
mod = {
  lfos = { { shape = "triangle", rate = 2 }, { shape = "sine", rate = 5.5 } },
  routes = {
    { source = "lfo1", target = "cutoff", depth = 30 },
    { source = "lfo2", target = "pitch_bend", depth = 0 },          -- route 2: closed
    { source = "mod_wheel", target = "mod.lfo1.rate", depth = 8 },  -- 2 to 10 Hz
    { source = "mod_wheel", target = "mod.route2.depth", depth = 0.1 },
    { source = "aftertouch", target = "mod.route2.depth", depth = 0.2 },
  },
},
```

`poly_aftertouch` is the pressure of the hardest-pressed key held: one value for the
channel, or for every channel without `channel`. A change made while a route moves a
target (from the menu or a CC) becomes its new setting, and saving the performance or
the voice saves the settings, not the modulated values. A MIDI System Reset sets the matrix
back to the current performance's (what a script set goes). At most 256 targets move at audio rate at once.

For a slow drift, an LFO of shape `smooth` at a low rate: `{ shape = "smooth", rate =
0.2 }`.

## Voices

Voice banks are 32-voice DX7 `.syx` files in `SD:/sysex/voice/`, in sub-folders if you
like. A number at the start of the name sets the bank number (`000003_brass.syx` is
bank 3). Files with no number are left out, and Problems says so: they are for the
[library](#the-library).

At boot only the folder is listed. Each bank is read the first time one of its voices is
used, so a big library does not slow the boot. A file too small to be a bank is logged at
boot. A file that turns out not to hold a bank is logged when it is first used, and is
skipped from then on.

Ways to get voices in:

- **The [library](#the-library),** for collections as they come: any names, folders and zips.
- **Edit Voice → Store** saves the current voice into a bank slot, and **Edit Voice → Keep** into
  the first free one of your favourites. (Of a file that holds more than one bank, the first is the one listed. The rest stays as it is.)
- **A bank dump** sent over MIDI is saved as a new bank (after the highest; never bank 1,
  the built-in one): `000006_received.syx`. The same one sent again is not saved again. It is compared only
  with the banks that were received so: one of your own sent back to the Pi becomes a second copy, and yours,
  with its waves, stays as it is.
- **TX802 files** load as normal banks.

### The library

Put collections of DX7 voices in `SD:/sysex/library/`, just as you got them: `.syx` files with any
names, in any folders, or whole `.zip` archives, which need not be unpacked. A file may hold banks,
single voices or several of either. They have no bank numbers, so a program change does not reach
them: you find a voice, hear it, and keep the ones you like.

- **TG menu → Library** has the folders and files (a zip is a folder too). Open a file and turn: each
  voice plays on the TG as you come to it. Of two with one name in a folder, the second is "NAME (2)". Empty places are passed over. Opening a file changes nothing until you turn.
- **Library → Find:** type part of a name in Text and press Select, then turn through Found. Words are
  looked for in the voices' names and in those of their files and folders, in any order and any case: `yamaha brass 1`. A
  sound that is there many times, under whatever names, is found once.
- **On the HDMI screen, Ctrl+F** anywhere in Library searches all of it as you type. The arrows play what
  they go to, and Enter or Esc closes the list. Found keeps what Text looked for, and is there once something was found.
- **To keep a voice,** press Select on it, or use Library → Keep. It goes into the first free place of a bank called
  Favourites, which is made when it is first needed (and another when it is full), and the TG has it from
  there. From then on it is a voice like any other, with a bank and a number. Edit Voice → Keep and
  the action `voice_keep` do the same with any voice, edits and all. One kept already is not kept twice.

Undo puts back the voice you had. A performance saves the voice itself, so it needs neither the library
nor the favourites to play it.

A bank in the library may have its waves beside it, as
[a numbered bank](#operator-waves-in-a-bank) may, in a zip too. Voices alike but for their waves are
two sounds.

The library is read when you first open it, in the background: the notes play on, and the menu says how far it is.
A Pi 4 takes about 2 seconds for 1,300 banks. Files that come or go over FTP are
seen the next time you open it. Nothing is written to the card but the favourites, so it works on a
[read-only card](#read-only-iron-and-lockdown) too, except for Keep.

### Operator waves in a bank

The operators' waves and TX81Z features (see [Operator waves](#operator-waves)) are
not part of a DX7 voice. A bank keeps them in a Lua file beside it, with the same name
and `.ops.lua` in place of `.syx`:

```lua
-- SD:/sysex/voice/000005_mybank.ops.lua
return {
  [3] = {                                        -- voice 3
    [1] = { wave = "W5", eg_shift = 24 },        -- its OP1
    [2] = { wave = "odd", amount = 40 },
  },
  [7] = { [6] = { tx81z = { mode = "fixed", coarse = 8, fine = 2, range = 3 } } },
  voices = { [3] = { ops_on = 62, algorithm = 40 } },   -- voice 3: OP6 off, a script's algorithm
}
```

`voices` has what else a DX7 bank cannot hold: the operators that are on, if any are off (`ops_on`,
as in a performance), and an algorithm of a script's (33-128). While no script has defined it, the DX7 algorithm in
the `.syx`, the nearest, plays.

Edit Voice → Store and Keep write it: a voice with any of these gets an entry, and one without loses
it. The file is removed when no voice has one. Selecting a voice applies its entry. The
`.syx` stays an ordinary DX7 bank, which other gear reads as before (without the waves).
A file with no bank of that name, or an entry that is not valid, is logged and
ignored.

### Identity Request

An editor finds which port a synth is on by the standard Identity Request. MiniDexed
answers it on the port it came from, from any input, the network too:

| Message | Bytes |
|---|---|
| The request | `F0 7E dd 06 01 F7` |
| The answer | `F0 7E dd 06 02 7D 4D 44 00 00 v1 v2 v3 xx F7` |

- `dd` is the device ID. MiniDexed has none of its own, so it answers any (as it takes
  tuning messages for any), with the one that was asked for. `7F`, every device, is the
  usual one.
- `7D 4D 44` is the non-commercial manufacturer ID, then "MD", as in MiniDexed's own SysEx.
- `v1 v2 v3` is the version: `01 06 00` for lua-1.6. `xx` is `00` for a release, and `01`
  for a build made after it.
- `lua.script_sysex = false` does not turn it off. A script can: a `midi.in` hook that
  returns `true` for the request.

### Operator waves over SysEx

The waves travel in MiniDexed's own SysEx messages, which other gear ignores. They follow
the script upload's header, `F0 7D 4D 44` (7D is the non-commercial manufacturer ID, then
"MD"). `n` is the MIDI channel (0-15), as in a DX7 dump; the message reaches every TG on
it.

| Message | Bytes |
|---|---|
| A voice's waves | `F0 7D 4D 44 10 0n vv <78 bytes> cs F7` (87 bytes) |
| One operator's byte | `F0 7D 4D 44 11 0n op ff xx F7`: operator `op` (0-5: OP1-OP6), byte `ff` (0-12, below) to `xx` |
| A request | `F0 7D 4D 44 12 0n F7`: the answer is a voice's waves (all zeros for a DX7 voice) |
| A bank's waves | `F0 7D 4D 44 13 0n vv <32 x 78 bytes> cs F7` (2505 bytes) |

`vv` is the format, 2. `cs` is a DX7-style checksum of the bytes after `vv`, up to
it: the two's complement of their sum, 7 bits. A voice's 78 bytes are 13 for
each operator, OP1 first (the DX7's own order is OP6 first):

| Byte | Field | Values |
|---|---|---|
| 0 | wave | 0-7: W1-W8; 8-10: even, odd, rich; 11: noise; 16-19: all, odds, evens, res; 20-23: czsaw, czsquare, czpulse, czdouble; 24-28: pdsaw, pdsquare, pdpulse, pddouble, pdsawpulse; 29-31: wsodd, wseven, wstilt; 32: wtscan; 64-127: a script's (only meaningful to a unit that has defined the same wave) |
| 1 | the wave's first parameter | 0-99 (amount, slope, centre) |
| 2 | its second | 0-99 (count, width) |
| 3 | amount velocity sensitivity | 0-7 |
| 4 | frequency system | 0: the DX7's, 1: TX81Z ratio, 2: TX81Z fixed |
| 5 | TX81Z coarse | 0-63 |
| 6 | TX81Z fine | 0-15 |
| 7 | TX81Z fixed range | 0-7 |
| 8 | EG shift | 0: off; 1, 2, 3: 48, 24, 12 dB |
| 9 | key curve | 0: the DX7's level scaling; 1-16: key curve N |
| 10 | random pitch (OP1's: the voice's; 0 in the others) | 0-7 |
| 11 | pitch EG range (OP1's) | 0-3: 8, 2, 1, 1/2 octaves |
| 12 | pitch EG by velocity (OP1's) | 0, 1 |

- **Send the DX7 dump first, then the waves.** A DX7 voice dump resets a TG's waves, so a
  recorded stream played back in order gives the whole voice, and a plain DX7 dump sent
  later makes it a DX7 voice again.
- **Dumps out:** a DX7 voice request is answered with the DX7 dump, followed by a `10`
  if the voice has waves. So is the dump on a program change
  (`midi.auto_voice_dump_on_pc`).
- **A bank's waves (`13`)** go with the DX7 bank dump received just before it, which is
  saved as a new bank; they are written as its `.ops.lua`. A DX7 bank request is answered with the bank dump,
  followed by a `13` if any of its voices has waves.
- **A later format** may have more bytes for each operator. MiniDexed reads the bytes it
  knows and skips the rest. **Format 1** (MiniDexed 1.5: 9 bytes an operator, 63 and 1737
  bytes) is still read, with bytes 9-12 as 0.
- `lua.script_sysex = false` does not turn these messages off: they change voices, not
  code. A `midi.in` hook sees them as it sees a DX7 dump.
- `synth.ExtSysEx` (in [`dx7voice.lua`](../src/cores/dexed/lua/dx7voice.lua)) has the command bytes, for a tool to use.

## Converting old `.ini` files

Run the converter on a copy of the old card. The first command converts the
card's settings and performances together. The other commands convert one
file at a time.

```sh
python3 tools/ini2lua.py sd /path/to/card
python3 tools/ini2lua.py config minidexed.ini -o minidexed.lua
python3 tools/ini2lua.py performance performance.ini -o performance.lua
```

Review the converter's output, then follow the [migration steps](quickstart.md#upgrading-from-an-older-minidexed)
to copy the result and check it by ear.
