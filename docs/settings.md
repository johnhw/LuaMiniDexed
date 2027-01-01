# Every setting

<!-- Made by tools/generate.lua from src/lua/configschema.lua: change a setting's text there. -->

Look up names, defaults and allowed values for the SD card's
`minidexed.lua` file. Search for the full name of a setting, such as
`sound.device`, or jump to its section below. For examples and the steps
to edit the file, see [The settings file](configuring.md#the-settings-file).

A selected [board preset](configuring.md#board-presets) can supply its own
values. A default of *not set* means the setting is optional or can be
inferred. To remove a board's pin or address, set the value to `false`.

**In this page:** [board](#board), [unit](#unit), [boot](#boot), [sound](#sound), [engine](#engine), [synth](#synth), [reverb](#reverb), [delay](#delay), [chorus](#chorus), [eq](#eq), [stereo](#stereo), [compressor](#compressor), [drive](#drive), [phaser](#phaser), [midi](#midi), [tempo](#tempo), [performance](#performance), [record](#record), [display](#display), [screen](#screen), [hd44780](#hd44780), [ssd1306](#ssd1306), [spi](#spi), [st7789](#st7789), [controls](#controls), [network](#network), [bluetooth](#bluetooth), [usb](#usb), [gamepad](#gamepad), [lua](#lua), [reset_button](#reset_button), [midi_led](#midi_led), [fault_led](#fault_led), [tuning](#tuning), [debug](#debug), [modules](#modules).

## board

Hardware preset: SD:/boards/NAME.lua sets what the board fixes (sound device, display, controls); a setting in this file replaces the board's (false takes a pin or an address of it away).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `board` | not set | a text | e.g. "pirate_audio"; nil: none |

## unit

This Pi: its name.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `unit.name` | `""` | a text | this Pi's name (letters, digits and -): recordings' folders, and the network's name always MiniDexed-NAME; empty: its animal (from its serial number), on the network only if another unit has the hostname |

## boot

The boot's mode: whether anything may write to the SD card, and what is left out so that it cannot disturb a performance (docs/configuring.md, Read-only, iron and lockdown, says how to get back).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `boot.mode` | `"normal"` | `"normal"`, `"readonly"`, `"iron"`, `"lockdown"`, `"headless-lockdown"` | normal; readonly: nothing writes to the SD card, from power on to power off (USB drives can still be written); iron: that, and less that could go wrong on a stage: no FTP, no live reload, no scripts or performances over MIDI, and a USB device not seen soon after the boot is ignored; lockdown: only MIDI without SysEx (serial and USB), the buttons, encoders and LCD or OLED: no network, HDMI, scripts or other USB devices; headless-lockdown: MIDI in and sound out, and nothing else. To write to the card again: the console's reboot normal, for one boot; from the lockdowns also MIDI, and the reset button held at power on. Try it first: reboot lockdown 5 on the console is that mode for 5 minutes |
| `boot.sdram` | `false` | `true` or `false` | true: the card's files are read into RAM after the start, and the SD card is not used any more: a save is lost at power off, unless sync (the console, an action, the SD Card menu, FTP's SITE SYNC) has written it to the card. Not kernels, firmware and recordings (sdram.lua's LeaveOut). With boot.mode readonly it can be saved to RAM but not synced; iron and the lockdowns always have it |
| `boot.usb_settle` | `60` | 5 to 3600 | iron and the lockdowns: s after the USB starts in which its devices are found; those may be unplugged and come back, others are ignored |

## sound

Sound output.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `sound.compressor` | not set | `true` or `false` | nil: each TG's compressor as the performance has it; true or false: every TG's on or off (off helps a Pi 2 with many TGs) |
| `sound.device` | `"pwm"` | `"pwm"`, `"i2s"`, `"hdmi"`, `"null"` | pwm (the headphone jack), i2s (a DAC board), hdmi (not on a Pi 5), or null (none: for a USB interface alone, or tests) |
| `sound.sample_rate` | not set | 22050 to 192000 | Hz; nil: engine.preset's, else 48000. HDMI has only 22050, 24000, 32000, 44100, 48000, 88200, 96000, 176400 and 192000 (the nearest is used), a DAC on a Pi 5 the same but for 24000 |
| `sound.chunk_size` | not set | 64 to 4096 | samples per audio buffer, all channels counted: smaller is less latency and more CPU; nil: engine.preset's, else 2304 for hdmi, else 256 on Pi 2 and up (1024 for quad_dac_8chan), 1024 on Pi 1 |
| `sound.dac_i2c_address` | not set | an address, 0x03-0x77 | the I2C address of a DAC that needs setting up over I2C (a PCM5122, say); nil: it is looked for |
| `sound.channels_swapped` | `false` | `true` or `false` | left and right swapped |
| `sound.quad_dac_8chan` | `false` | `true` or `false` | eight channels, one per TG (a Pi 5 only, with engine.tone_generators = 8 and the i2s device) |
| `sound.also_hdmi` | not set | `true` or `false` | the sound to HDMI as well as to the device (pwm or i2s), resampled to HDMI's clock; the device's own sound is untouched (not on a Pi 5 or a single-core Pi: 1 or Zero; nor with quad_dac_8chan, nor at a sample rate HDMI has not); nil: when the screen is on |
| `sound.also_usb` | `false` | `true` or `false` | experimental, tried on no hardware yet: the sound to a USB audio interface as well as to the device, resampled to its clock (a class-compliant one, on a Pi 4 or 5, at sound.sample_rate). For USB alone: sound.device = "null" with it |
| `sound.usb_transfer` | `1` | 1 to 3 | with sound.also_usb, ms of sound in a USB transfer, two of which wait: more if it clicks (the console's stats: errors, or it ran dry), at the price of latency |
| `sound.master_volume` | `27` | 0 to 127 | the volume that a new card starts with; from then on the Pi starts with the one it was left at (sound.start_limit), until this is changed. The gain is its square: 27 is -27 dB, 64 -12 dB, 127 full |
| `sound.start_limit` | `64` | 0 to 127 | the Pi starts with the volume that it was left at, but no louder than this (or than sound.master_volume, if that is more); 0: always with sound.master_volume |
| `sound.effects_route` | not set |  | the effects' order, each from one bus (main, reverb, delay) to another, e.g. { { effect = "chorus", from = "main", to = "main" }, { effect = "reverb", from = "reverb", to = "main" } }; nil: the default route (docs/configuring.md, Effects) |

## engine

Synthesizer.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `engine.type` | `"msfa"` | `"msfa"`, `"mki"`, `"opl"` | msfa (modern), mki (Mark I) or opl; mki and opl play the operator waves W1-W8 only, the others as a sine |
| `engine.preset` | not set | a text | a TG preset (lua/tgpresets.lua): its TG count, sample rate, chunk size and maybe polyphony and oversampling, for each of them this file leaves out: "16x32x2x48", "16x32x4x48", "32x32x2x48", "8x16x16x48", "8x32x8x48", "TG16 192kHz", "TG16 48kHz", "TG16 48kHz safe", "TG16 96kHz", "TG32 48kHz", "TG32 96kHz", "TG64 48kHz", "TG64x32 48kHz", "default", "risky", "super-safe"; nil: none |
| `engine.tone_generators` | not set |  | 1 to 64 (1 on a Pi 1); nil: engine.preset's, else 32 on a Pi 4 or 5, 8 on a Pi 2 or 3, 1 on a Pi 1 |
| `engine.polyphony` | not set |  | notes per TG, up to 64 (a performance can set a TG's own: polyphony); nil or 0: engine.preset's if it has one, else 32 (1536 / TGs above 48 TGs) on a Pi 4 or 5, 16 (128 / TGs above 8 TGs) on a Pi 2 or 3, 8 on a Pi 1; fewer with engine.oversampling (32 TGs at 2: 24) |
| `engine.oversampling` | not set | 1 to 32 | the TGs' sound, whichever synth they play, made at this many times sound.sample_rate and brought back down to it: 1, 2, 4, 8, 16 or 32 (the pad, the SID, the analogue synth and the drums: 2 at least; the SID 4 at most at 48 kHz); less aliasing, and as many times the CPU a note; nil: engine.preset's, else 1 |
| `engine.cpu_guard` | `true` | `true` or `false` | fewer notes per TG before the sound can break up: as the Pi nears socmaxtemp (cmdline.txt), when audio chunks near their time, and half while the CPU is slowed |

## synth

The voices' parameters: what the menus call them, how far they go, what a new voice starts with (docs/configuring.md, The voice's parameters).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `synth.params` | `{}` |  | by a parameter's name (an operator's: op.NAME), any of label, init, min, max, step and hide, e.g. { ["op.level"] = { label = "Volume", init = 90 }, ["op.coarse"] = { max = 8 } } |

## reverb

Reverb: the type, what both types take (0-1), and Dattorro's own; each performance may override any effect setting.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `reverb.type` | `"plate"` | `"plate"`, `"dattorro"` | plate, or dattorro (Jon Dattorro's, from his 1997 paper) |
| `reverb.size` | `0.7` | 0 to 1 | how long the tail is: higher is longer |
| `reverb.high_damp` | `0.5` | 0 to 1 | the loss of highs in the tail |
| `reverb.low_damp` | `0.5` | 0 to 1 | the loss of lows in the tail: the plate only |
| `reverb.low_pass` | `0.3` | 0 to 1 | darkens the reverb: the plate's output filter, Dattorro's input bandwidth (lower is darker) |
| `reverb.diffusion` | `0.65` | 0 to 1 | lower makes the tail more echoey (the plate's best: 0.65) |
| `reverb.level` | `1` | 0 to 4 | the tail's level (0: off) |
| `reverb.enabled` | `true` | `true` or `false` | false: out of the route (the TGs' reverb sends go nowhere) |
| `reverb.dattorro.predelay` | `0` | 0 to 500 | ms before the tail starts |
| `reverb.dattorro.input_diffusion_1` | `0.75` | 0 to 0.9 | the first two input allpasses: how much the input is smeared |
| `reverb.dattorro.input_diffusion_2` | `0.625` | 0 to 0.9 | the other two |
| `reverb.dattorro.modulation` | `1` | 0 to 4 | the depth of the tail's chorus (1: the paper's) |
| `reverb.dattorro.modulation_rate` | `1` | 0 to 10 | Hz |
| `reverb.dattorro.size` | `1` | 0.25 to 2 | scales every delay (1: the paper's) |
| `reverb.dattorro.tank_modulation` | `0` | 0 to 8 | the depth of a slower chorus on the tank's long delays (0: none): a long tail rings less |
| `reverb.dattorro.low_cut` | `0` | 0 to 1000 | Hz, a high pass in the tank (0: none): a long tail does not boom |
| `reverb.dattorro.freeze` | `false` | `true` or `false` | holds the tail (what comes in is not added) until it is false again |

## delay

Feedback delay: fed from each TG's delay send, each echo darker than the last; level 0 is off.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `delay.time_left` | `375` | 1 to 2000 | ms |
| `delay.time_right` | `500` | 1 to 2000 | ms |
| `delay.sync_left` | `"off"` | `"off"`, `"1/32"`, `"1/16t"`, `"1/16"`, `"1/8t"`, `"1/16d"`, `"1/8"`, `"1/4t"`, `"1/8d"`, `"1/4"`, `"1/2t"`, `"1/4d"`, `"1/2"`, `"1/2d"`, `"1/1"` | in time with the tempo, in place of time_left: "1/8", "1/8d" (dotted), "1/8t" (triplet), ... |
| `delay.sync_right` | `"off"` | `"off"`, `"1/32"`, `"1/16t"`, `"1/16"`, `"1/8t"`, `"1/16d"`, `"1/8"`, `"1/4t"`, `"1/8d"`, `"1/4"`, `"1/2t"`, `"1/4d"`, `"1/2"`, `"1/2d"`, `"1/1"` | the same for the right |
| `delay.feedback` | `0.5` | 0 to 0.95 | each echo's gain from the last |
| `delay.tone` | `10000` | 100 to 20000 | Hz, the low pass on each echo (20000: none) |
| `delay.ping_pong` | `0` | 0 to 1 | 1 bounces the echoes between left and right |
| `delay.level` | `0` | 0 to 4 | the echoes' level (0: off) |
| `delay.reverb_send` | `0` | 0 to 1 | how much of the echoes go on into the reverb |
| `delay.enabled` | `true` | `true` or `false` | false: out of the route |

## chorus

Chorus: three swept voices, left, centre and right, added to the TGs' mix; level 0 is off.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `chorus.rate` | `0.6` | 0.05 to 5 | Hz, the sweep |
| `chorus.depth` | `2` | 0 to 10 | ms, each voice's sweep either side of the delay |
| `chorus.delay` | `12` | 5 to 30 | ms, the voices' centre |
| `chorus.level` | `0` | 0 to 2 | the voices' level (0: off; 1: as loud as the dry) |
| `chorus.enabled` | `true` | `true` or `false` | false: out of the route |

## eq

Equalizer on the whole mix, after the effects: a low shelf, three peaks, a high shelf; a band at 0 dB is off, and all at 0 dB take the EQ out of the path.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `eq.low_freq` | `100` | 20 to 20000 | Hz, the low shelf's midpoint (half its gain) |
| `eq.low_gain` | `0` | -24 to 24 | dB (0: off) |
| `eq.mid1_freq` | `400` | 20 to 20000 | Hz, peak 1's centre |
| `eq.mid1_gain` | `0` | -24 to 24 | dB (0: off) |
| `eq.mid1_q` | `1` | 0.1 to 10 | higher is narrower (1: about 1.4 octaves) |
| `eq.mid2_freq` | `1500` | 20 to 20000 | Hz, peak 2's centre |
| `eq.mid2_gain` | `0` | -24 to 24 | dB (0: off) |
| `eq.mid2_q` | `1` | 0.1 to 10 | higher is narrower (1: about 1.4 octaves) |
| `eq.mid3_freq` | `5000` | 20 to 20000 | Hz, peak 3's centre |
| `eq.mid3_gain` | `0` | -24 to 24 | dB (0: off) |
| `eq.mid3_q` | `1` | 0.1 to 10 | higher is narrower (1: about 1.4 octaves) |
| `eq.high_freq` | `8000` | 20 to 20000 | Hz, the high shelf's midpoint (half its gain) |
| `eq.high_gain` | `0` | -24 to 24 | dB (0: off) |
| `eq.enabled` | `true` | `true` or `false` | false: out of the route |

## stereo

The stereo field of the whole mix, after the EQ: its width and its position; at width 1 and position 0 (the default) it is out of the path.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `stereo.width` | `1` | 0 to 2 | 0 mono, 1 as it is, 2 twice as wide (the side signal's gain: a centred sound keeps its level) |
| `stereo.position` | `0` | -1 to 1 | -1 all left, 0 as it is, 1 all right: the field moved, the far channel crossing over at constant power |
| `stereo.enabled` | `true` | `true` or `false` | false: out of the route |

## compressor

Compressor on the whole mix, last (before sound.master_volume): the TGs' compressor's settings (each TG has its own, compressor in its performance settings), the channels linked; off until enabled.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `compressor.pre_gain` | `0` | -24 to 24 | dB before it |
| `compressor.threshold` | `-12` | -60 to 0 | dBFS: compression starts above it (the mix's level, before the master volume) |
| `compressor.ratio` | `2` | 1 to 20 | dB in for each dB out above the threshold (1: none) |
| `compressor.attack` | `5` | 1 to 1000 | ms, the gain's time constant down |
| `compressor.release` | `200` | 10 to 5000 | ms, and up |
| `compressor.enabled` | `false` | `true` or `false` | true: on (off by default) |

## drive

Overdrive on the whole mix, first (before the chorus, the reverb, the EQ and the compressor): each TG's overdrive, on the TGs' mix; at 0 dB (the default) it is out of the path.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `drive.gain` | `0` | 0 to 60 | dB of gain into a warm saturation, the level made up again (as each TG's overdrive, on the whole mix); 0: off |
| `drive.enabled` | `true` | `true` or `false` | false: out of the route |

## phaser

Phaser or flanger on the whole mix, after the drive: notches swept up and down, the right channel's ahead of the left's; mix 0 (the default) is off.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `phaser.type` | `"phaser"` | `"phaser"`, `"flanger"` | phaser: allpass stages, notches spread out; flanger: a short delay, a comb of evenly spaced notches |
| `phaser.rate` | `0.3` | 0.02 to 10 | Hz, the sweep |
| `phaser.depth` | `0.7` | 0 to 1 | how far it sweeps: the phaser's notches up to three octaves either side of freq, the flanger's delay from 0 to twice delay |
| `phaser.freq` | `600` | 100 to 4000 | Hz, the phaser's sweep's middle |
| `phaser.delay` | `2.5` | 0.5 to 10 | ms, the flanger's sweep's middle |
| `phaser.stages` | `6` | 2 to 12 | the phaser's allpass stages, an even number (half as many notches): 4 is gentle, 12 deep |
| `phaser.feedback` | `0.5` | -0.9 to 0.9 | fed back from the output to the input: deeper notches and ringing peaks; negative turns them over |
| `phaser.spread` | `90` | 0 to 180 | degrees the right channel's sweep is ahead of the left's (0: both alike) |
| `phaser.mix` | `0` | 0 to 1 | how much of it is heard: 0 off, 0.5 the deepest notches, 1 the wet alone (a vibrato) |
| `phaser.enabled` | `true` | `true` or `false` | false: out of the route |

## midi

MIDI.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `midi.baud_rate` | `31250` | 300 to 3000000 | serial MIDI |
| `midi.thru` | `{}` |  | routes, each message from one device sent on to another as it arrives, e.g. { { from = "umidi1", to = "ttyS1" } } |
| `midi.thru_ignore_clock` | `false` | `true` or `false` | true: the thru routes leave out the MIDI clock |
| `midi.thru_ignore_active_sensing` | `false` | `true` or `false` | true: the thru routes leave out active sensing |
| `midi.program_change` | `true` | `true` or `false` | false: ignore program changes |
| `midi.expand_pc_across_banks` | `true` | `true` or `false` | program changes 0-127 select from four banks in a row (false: 0-31 only, in the bank selected) |
| `midi.notes_off_by_device` | `false` | `true` or `false` | true: All Notes Off (CC 123) from one MIDI input ends the notes only of TGs that hear that input (a TG's device): for several players, each at a keyboard, or a drone on a TG whose channel is off; false: of every TG on its channel, and of those whose channel is off |
| `midi.ignore_all_notes_off` | `false` | `true` or `false` | true: All Notes Off (CC 123) is ignored, for a keyboard or DAW that sends it when it should not |
| `midi.auto_voice_dump_on_pc` | `false` | `true` or `false` | a voice selected (program change, the menus) is sent out as a voice dump, on the TG's channel |
| `midi.voice_dump_device` | `"ttyS1"` | a text | the device auto_voice_dump_on_pc sends it out of, and a TG's menu DX7 Exchange its voices and banks |
| `midi.dx7_channel` | `1` | 1 to 16 | the MIDI channel of the DX7 at that device (DX7 Exchange) |
| `midi.headerless_sysex_voices` | `false` | `true` or `false` | true: a bank file of exactly 4096 bytes (the voice data with no SysEx header) is loaded too. Read at boot |
| `midi.program_out` | not set | a text | a device (e.g. "ttyS1") that voice changes made in the menus go out of, as bank select and program change; nil: not sent |
| `midi.cc` | a list: `minidexed.lua` has it |  | what each CC (0-119) does, [CC] = what: a TG setting ("cutoff", "pitch_bend.range"; docs/configuring.md, MIDI) on the TGs of the CC's channel; "tg3.volume" (TG 3's) or "all.expression" (every TG's) or an effect's ("reverb.size") on any channel a TG listens to; any of these with a - before it, the other way round; "action:NAME" or a button { click = "action", long_press = ... } on controls.midi_channel |
| `midi.nrpn` | `{}` |  | what each NRPN moves, ["MSB:LSB"] = what (or by its number, MSB \* 128 + LSB): a setting named as in midi.cc, e.g. { ["1:20"] = "cutoff", ["1:21"] = "tg2.volume" }. (The RPNs for the bend range and the tuning need nothing here) |
| `midi.controls` | a list: `minidexed.lua` has it |  | what the knobs and faders of a controller file do (SD:/controllers), by their names there: a target as MIDI learn has it ("macro1", "tg2.cutoff", "reverb.size"), or false for nothing. The names it does not have here do as ever: knob1 to knob8 the macros, fader1 to fader8 the TGs' volumes |
| `midi.din_controller` | `""` | a text | the controller file for the serial MIDI input, by its name in SD:/controllers ("oxygen61"): a USB device is known by its own name |
| `midi.learn_pickup` | `false` | `true` or `false` | a knob learnt (MIDI learn) moves its parameter only once it reaches the parameter's value, so the value does not jump |

## tempo

Tempo: the beat that scripts time arpeggios, sequences and LFOs by; a performance may set its own bpm.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `tempo.bpm` | `120` | 20 to 300 | beats a minute of the internal clock |
| `tempo.time_signature` | `"4/4"` | `"2/4"`, `"3/4"`, `"4/4"`, `"5/4"`, `"6/4"`, `"7/4"`, `"3/8"`, `"5/8"`, `"6/8"`, `"7/8"`, `"9/8"`, `"10/8"`, `"11/8"`, `"12/8"`, `"13/8"`, `"15/8"` | how long a bar is, for the looper, sequences, cues and live.sync; a beat stays a quarter note: a bar of 6/8 has 3. A performance may set its own (time_signature = "3/4") |
| `tempo.source` | `"auto"` | `"auto"`, `"internal"`, `"midi"` | what drives the beat: internal (the bpm), midi (the MIDI clock that comes in) or auto (the MIDI clock while one comes in, else internal) |
| `tempo.swing` | `50` | 50 to 75 | % of each pair of 1/8, 1/16 or 1/32 steps the first takes: 50 is straight, 67 a triplet feel |
| `tempo.clock_out` | not set | a text | a device (e.g. "ttyS1") the internal clock goes out of: 24 clocks a beat, start, stop and continue; nil: not sent |

## performance

Performances.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `performance.select_channel` | `"off"` | 1-16, `"omni"` or `"off"` | program changes on this channel select performances; on the other channels (all, if off) they select voices |
| `performance.select_to_load` | `false` | `true` or `false` | the menu loads a performance only when it is selected |
| `performance.fade_ms` | `20` | 0 to 1000 | ms the output fades out before a performance loads (the notes stop) and in after; 0: no fade, the notes go on |
| `performance.tails` | `false` | `true` or `false` | the echoes and the reverb of a performance ring on as the next one loads: only its notes fade out. Its effects then go over to the next one's |

## record

Recording: the output kept in memory as it plays, saved as a WAV file when it stops (the sound waits while it is written: about 2 s a minute of stereo, half that as 16-bit); the actions record_toggle, record_save and record_abort, and the Record menu.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `record.mode` | `"off"` | `"off"`, `"once"`, `"loop"` | off (no memory used); once: from a start until a stop (or the memory is full), then saved; loop: always recording, a save keeps the last record.seconds |
| `record.seconds` | `600` | 1 to 10800 | the longest recording (once; not with record.save = "background"), or what a save keeps (loop); less if the memory has not the room (stereo: 23 MB a minute) |
| `record.save` | `"stop"` | `"stop"`, `"background"` | stop: the sound is muted while a recording is written, once it has stopped; background: it is written while you play, and nothing waits for it. Once: as it is recorded, so it is as long as the card has room (record.seconds, save_on_stop and abort_on_panic do not matter then); loop: a save writes the last record.seconds, and the next goes on where it ended. From the next recording. Not on a Pi with one core |
| `record.format` | `"float"` | `"float"`, `"16"` | float: 32-bit, as the mix is; 16: 16-bit, dithered, written in half the time |
| `record.source` | `"mix"` | `"mix"`, `"dry"` | mix: the output, effects and all; dry: the TGs before the effects (at the master volume; the stereo output only). From the next start |
| `record.target` | `"auto"` | a text | where files go: auto, the first USB drive if one is plugged in, else the card; "SD:", "USB:", "USB2:" (a second drive) or "USB3:", only that; or a USB drive's name, "MYTAKES" (11 characters at most, capitals or not): that drive, whichever port it is in |
| `record.naming` | `"auto"` | `"auto"`, `"basic"`, `"custom"` | the files' folder: auto, recordings/NAME/SESSION/ (unit.name, or the Pi's animal, and the session's two words, new each boot: recordings/tiger/acre-ruby/); basic, recordings/; custom, record.path/. Files are 0001.wav, 0002.wav, ...: one more than the highest there; with auto, than in any session's folder |
| `record.path` | `"recordings"` | a text | record.naming = "custom": the folder, on record.target's volume, made if it is missing |
| `record.midi` | `"both"` | `"both"`, `"in"`, `"out"`, `"off"` | a MIDI file beside each recording (0001.mid), timed to fit the WAV: in, what came in (every device, before scripts and routing: track 1); out, what each TG was given after them (a track each); both; or off |
| `record.audio` | `true` | `true` or `false` | save the sound as a WAV file; false: a save writes only the MIDI file and the patch (record.midi, record.patch), at once (the recording's memory is still used: it sets the time saved) |
| `record.patch` | `true` | `true` or `false` | with each WAV, the performance as it was when recording started, as a performance file beside it (0001.lua: load it to play as it was); if it was changed by the time of the save, that beside it too (0001-end.lua) |
| `record.save_on_stop` | `true` | `true` or `false` | once: a stop saves at once |
| `record.abort_on_panic` | `true` | `true` or `false` | a panic message (All Sound Off, All Notes Off, System Reset) stops a save; what was recorded is kept |
| `record.reserve_mb` | `-1` | -1 to 4096 | MB left for others of the memory for large blocks (the sounds of the sampler, the pad and the granular synth), when the recording's is set aside; -1: a third of it, if the kernel has another synth than the DX7 |

## display

Display: which one, its size in characters, what it shows; its own settings are in the section of its type.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `display.segments` | not set |  | auxiliary HT16K33 displays in reading order (docs/segments.md), e.g. { { address = 0x70, digits = 4 } } |
| `display.type` | `"none"` | `"none"`, `"hd44780"`, `"ssd1306"`, `"st7789"` | none, hd44780, ssd1306 or st7789 |
| `display.columns` | not set | 1 to 40 | nil: the display's (config.Displays): 16 on an HD44780, 20 on a 128-pixel SSD1306, 15 on a 240-pixel ST7789 (30 with small_font) |
| `display.rows` | not set | 1 to 8 | nil: 2 (an SSD1306: a row per 16 pixels) |
| `display.midi_activity` | `false` | `true` or `false` | the last column of line 1 flashes \* for a note, ~ for a CC |
| `display.show_midi_edits` | `true` | `true` or `false` | a voice parameter changed by SysEx (an editor) is shown for a moment |
| `display.show_cc_edits` | `true` | `true` or `false` | a value a CC moves (the CC map, MIDI learn) is shown for a moment |
| `display.welcome` | `"LuaMiniDexed"` | a text | shown at power on until a control or a PC key is first used (a turn or press for the menus does nothing else), each line centred; one line has the IP address put under it once the network is up; \\n splits the lines (and leaves the address out); "": none (at the next boot) |

## screen

HDMI screen: panes of the log and of scripts' text, at a fixed frame rate (lua/screen.lua).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `screen.enabled` | `true` | `true` or `false` | the HDMI screen (1920x1080): the dashboard, or the log without one (screen.dashboard); false: no framebuffer at all, no cost to the sound (at the next boot) |
| `screen.fps` | `30` | 1 to 60 | frames a second the screen is drawn at |
| `screen.budget_us` | `4000` | 200 to 30000 | us a frame may spend drawing; what is left waits for the next frame |
| `screen.margin_x` | `4` | 0 to 40 | columns kept clear at the left and the right (a TV may not show the picture's edges: overscan); the default layout and panels keep inside |
| `screen.margin_y` | `2` | 0 to 20 | rows kept clear at the top and the bottom, as margin_x |
| `screen.splash` | `""` | a text | a picture (screen.picture: tools/ansi2lua.py; the card has SD:/pictures/logo.lua) shown alone at power on, centred, faded in from white; the sound starts after it, 1.5 s later; "": none (at the next boot) |
| `screen.splash_white_ms` | `0` | 0 to 10000 | ms the screen is held white before the splash fades in (a monitor may take seconds to show a new signal); the sound starts later by as much |
| `screen.splash_fade_ms` | `1000` | 0 to 10000 | ms the splash takes to fade in from white |
| `screen.splash_ease` | `2` | 0.1 to 8 | the fade's ease-in: the picture's share is the time's share to this power (1: even; 2, 3: slower at first) |
| `screen.splash_ms` | `500` | 0 to 10000 | ms the splash is held after the fade |
| `screen.splash_row` | `8` | 0 to 59 | rows down from the top the splash starts |
| `screen.blank_after_ms` | `0` | 0 to 86400000 | ms with no input (the controls, a PC key, MIDI, a menu event) before the screen goes black, against burn-in on a stage TV or an OLED panel (10 minutes: 10 \* 60000); input shows it again and does what it always does; 0: never |
| `screen.panes` | not set |  | the screen's panes, up to 16, each { name, kind = "log" or "text", x, y, w, h (cells, from 0; the frame's outside), fg, bg, level, source, wrap, border = "single" or "double", title, ... } (docs/configuring.md, HDMI screen); frames may share their lines; nil: one log pane, the whole screen within the margins |
| `screen.dashboard` | `"hdmilayout"` | a text | the script that lays the screen out as a dashboard, by name: SD:/lua/library/NAME.lua (else SD:/lua/scripts/), loaded at boot if there is a screen (not in safe mode); changed, the old one goes and the new one comes; one not found is a problem; "": none, the screen as screen.panes has it |
| `screen.theme` | `""` | a text | the colour theme of the dashboard and every layout of panels: plain, midnight, neon, ember, or one a script adds (lua/themes.lua); one a script sets (panels.set_theme) stands over it while the script is loaded; one not known is a problem; "": the default theme (themes.Default) |

## hd44780

HD44780 character LCD (display.type = "hd44780"): on GPIO pins, or on an I2C backpack.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `hd44780.i2c_address` | not set | an address, 0x03-0x77 | nil: on GPIO pins; an I2C backpack is often 0x27 |
| `hd44780.pin_enable` | `17` | a GPIO pin, 1-27 | without a backpack: the pin of the LCD's E |
| `hd44780.pin_register_select` | `4` | a GPIO pin, 1-27 | its RS |
| `hd44780.pin_read_write` | not set | a GPIO pin, 1-27 | nil: not connected |
| `hd44780.pin_data4` | `22` | a GPIO pin, 1-27 | its D4 to D7: the LCD is driven by four data lines |
| `hd44780.pin_data5` | `23` | a GPIO pin, 1-27 | D5 |
| `hd44780.pin_data6` | `24` | a GPIO pin, 1-27 | D6 |
| `hd44780.pin_data7` | `25` | a GPIO pin, 1-27 | D7 |

## ssd1306

SSD1306 OLED on I2C (display.type = "ssd1306").

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `ssd1306.i2c_address` | `0x3C` | an address, 0x03-0x77 | 0x3C on most; 0x3D on some |
| `ssd1306.controller` | `"ssd1306"` | `"ssd1306"`, `"sh1106"` | sh1106: the display has that one (many of 1.3 inches; 128 x 64 only: set the height too) |
| `ssd1306.width` | `128` | `128`, `132` | 128, or 132 (SSD1305) |
| `ssd1306.height` | `32` | `32`, `64` | 32 or 64 |
| `ssd1306.rotate` | `false` | `true` or `false` | turned by 180 degrees |
| `ssd1306.mirror` | `false` | `true` or `false` | left and right the other way round |

## spi

SPI bus (for the ST7789).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `spi.bus` | not set | 0 to 6 | 0 for any Pi (GPIO 10, 11, 8, 7), 3-6 on a Pi 4; nil: 0 for an ST7789, else none |
| `spi.mode` | `0` | 0 to 3 | the SPI mode: some ST7789s need 3 |
| `spi.clock_khz` | `15000` | 1000 to 125000 | kHz, the bus's speed |

## st7789

ST7789 colour display on SPI (display.type = "st7789").

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `st7789.data` | not set | a GPIO pin, 1-27 | the D/C pin |
| `st7789.select` | `0` | 0 to 1 | the chip select: 0 is CE0 (GPIO 8 on bus 0), 1 is CE1 (GPIO 7) |
| `st7789.reset` | not set | a GPIO pin, 1-27 | nil: none |
| `st7789.backlight` | not set | a GPIO pin, 1-27 | nil: none |
| `st7789.width` | `240` | 1 to 480 | pixels |
| `st7789.height` | `240` | 1 to 480 | pixels |
| `st7789.rotation` | `0` | `0`, `90`, `180`, `270` | degrees: 0, 90, 180 or 270 |
| `st7789.small_font` | `false` | `true` or `false` | twice as many letters a line |

## controls

Controls: buttons and rotary encoders whose triggers (click, double_click, long_press, hold, turn, press_turn) run actions (docs/configuring.md, Controls: select, menu, mute, volume_up, tune_down:5, ...), or a list of them in order ({ "perf:2", "set:reverb.level=0.6" }).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `controls.locked` | `false` | `true` or `false` | true: the panel starts locked, for a box among strangers: its knobs, buttons and menus do nothing until one is held for 2 s (the action lock, and Lock in the main menu, lock it again) |
| `controls.double_click` | `400` | 10 to 5000 | ms from the first press in which a second one makes it a double click |
| `controls.long_press` | `400` | 10 to 5000 | ms a button is held for a long press |
| `controls.midi_channel` | `"omni"` | 1-16, `"omni"` or `"off"` | the channel of midi.cc's actions and buttons |
| `controls.midi_notes` | `false` | `true` or `false` | midi.cc's actions and buttons are notes of those numbers (note on is pressed), not CCs |
| `controls.guard` | `true` | `true` or `false` | bad wiring kept from doing harm: a shorted LED's or display's pin is not driven, a button that chatters or an encoder pin with a signal on it is switched off (each is a problem: the menu's Problems); false: nothing is looked at |
| `controls.encoders` | a list: `minidexed.lua` has it |  | rotary encoders: each detent runs the turn action with +1 or -1 steps, or press_turn while the switch is held; the switch is a button. resolution: "full" (the default); "half" for a knob that takes two detents to move one step, "quarter" for one that takes four |
| `controls.buttons` | `{}` |  | GPIO buttons, e.g. { pin = 5, click = "mute", long_press = "tune_reset" }; hold (with hold_time, ms) fires once when held that long |

## network

Network.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `network.enabled` | `false` | `true` or `false` | the master switch: false, no network at all (the device is not started, nor any service below) |
| `network.type` | `"wlan"` | `"wlan"`, `"ethernet"` | wlan (Wi-Fi) or ethernet (a cable) |
| `network.hostname` | `"MiniDexed"` | a text | the name on the network (DHCP, mDNS): letters, digits and - |
| `network.dhcp` | `true` | `true` or `false` | false: the addresses below |
| `network.ip_address` | not set | `"a.b.c.d"` | the Pi's address, with dhcp = false |
| `network.subnet_mask` | not set | `"a.b.c.d"` | and its network's mask |
| `network.default_gateway` | not set | `"a.b.c.d"` | the router's address: needed only with local_only = false |
| `network.dns_server` | not set | `"a.b.c.d"` | the DNS server's address |
| `network.local_only` | `true` | `true` or `false` | only this network: nothing is sent to the router, nor taken that came through it (the Internet). false: beyond it too |
| `network.ftp` | `false` | `true` or `false` | the FTP server (port 21; transfers on ports 9000-9015): the SD card's files, for anyone on the network; SITE REBOOT reboots, SITE REBOOT NORMAL into a boot that can write a read-only card |
| `network.ftp_user` | `"admin"` | a text | its user name |
| `network.ftp_password` | `"admin"` | a text | and password (sent in plain text: FTP has no encryption) |
| `network.mdns` | `true` | `true` or `false` | announce the services on (mDNS, as HOSTNAME.local) |
| `network.telnet` | `false` | `true` or `false` | the console over the network (telnet HOST): every command of the serial console, Lua included, for anyone on the network; and the log |
| `network.telnet_port` | `23` | 1 to 65535 | its TCP port |
| `network.syslog` | `false` | `true` or `false` | the log, sent to a syslog server (python3 tools/syslogserver.py on that computer shows it) |
| `network.syslog_server` | not set | `"a.b.c.d"` | that server's address |
| `network.syslog_port` | `8514` | 1 to 65535 | its UDP port |
| `network.osc` | `false` | `true` or `false` | Open Sound Control over UDP (osc.lua): MIDI, every setting and the actions, for anyone on the network |
| `network.osc_port` | `8000` | 1 to 65535 | its UDP port |
| `network.osc_reply_port` | `0` | 0 to 65535 | where answers go (/get, /ping): this port of the sender (TouchOSC: 9000); 0: the port it sent from |
| `network.rtp_midi` | `true` | `true` or `false` | RTP-MIDI (AppleMIDI, UDP ports 5004-5005): MIDI from a Mac, iOS or rtpMIDI |
| `network.udp_midi` | `false` | `true` or `false` | MIDI over UDP |
| `network.udp_midi_port` | `1999` | 1 to 65535 | its UDP port: received on, and sent to |
| `network.udp_midi_address` | not set | `"a.b.c.d"` | where it sends; nil: broadcast, 0.0.0.0: does not send |
| `network.web_midi` | `false` | `true` or `false` | MIDI for a page in a browser on this network: the live page's Network (docs/patch_editor.md). It can play, and look at and set every parameter, with no password; and a site that somebody here visits could pass for such a page |
| `network.web_midi_port` | `8080` | 1 to 65535 | its TCP port |
| `network.web_midi_origins` | `"https://johnhw.github.io"` | a text | whose pages may connect, beside a file on the computer and its own server: where they are from, apart by spaces (the patch editor's own page; \*: anyone's) |

## bluetooth

Bluetooth.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `bluetooth.midi` | `false` | `true` or `false` | experimental, tried on a Pi 4 alone, and only in a kernel built with BLE=1, for a Pi 3 or 4: MIDI over Bluetooth Low Energy; a tablet, phone or computer finds the Pi by network.hostname and plays it (device ble). Anyone near can: there is no pairing. It needs a firmware file and enable_uart=1 (docs/configuring.md) |

## usb

USB.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `usb.gadget` | `false` | `true` or `false` | the Pi is a USB MIDI device for a computer (on its USB OTG port: a Pi 4's USB-C), in place of a host for USB keyboards. Not on a Pi 5 |
| `usb.gadget_pin` | not set | a GPIO pin, 1-27 | with usb.gadget, a pin read at boot: low (grounded) gives gadget mode, high (left open) host mode; nil: none |
| `usb.gadget_vendor` | `0x1209` | 1 to 65535 | the USB ID a computer sees, its vendor half (0x1209: pid.codes) |
| `usb.gadget_product` | `0xF043` | 1 to 65535 | and its product half (0xF043: MiniDexed): a computer may remember a name by the ID, so change this if a new name does not show |
| `usb.gadget_maker` | `"probonopd"` | a text | the maker's name it sees (letters without accents) |
| `usb.gadget_name` | `"MiniDexed"` | a text | the device's: what its MIDI port is called (letters without accents). Notes from other inputs wait 0.17 s each time the computer lets go of it |

## gamepad

USB game controllers (lua/gamepad.lua): the D-pad, A and B work the menus, Start is panic, X plays a chord, the left stick bends; each can be bound to an action, notes or a CC.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `gamepad.enabled` | `true` | `true` or `false` | its controls do what they are bound to (false: nothing; they are still mod matrix sources) |
| `gamepad.bindings` | `{}` |  | over the default, e.g. { x = "mute", lb = "cc:64", a = "note:60", ["y+start"] = "reset", left_y = "cc:74", guide = false }: an action, "note:N", "chord:N+N", "cc:N", "bend", "aftertouch" or false; "held+button" with another held |
| `gamepad.dead_zone` | `0.12` | 0 to 0.9 | of a stick's travel either side of the middle, read as 0; a trigger moves nothing before it |
| `gamepad.channel` | `1` | 1 to 16 | the channel of what a pad plays |

## lua

Lua scripts and the watchdog.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `lua.scripts` | `true` | `true` or `false` | load SD:/lua/scripts/\*.lua at boot; false: no user scripts |
| `lua.always_load` | `""` | a text | scripts of SD:/lua/library that are there whatever performance plays, by name, apart by spaces: "setlist" (Always in Performance > Scripts) |
| `lua.script_sysex` | `true` | `true` or `false` | accept scripts and performances over MIDI SysEx, the performance asked for, and values asked for and set by name (tools/lua-sysex.py, the patch editor's Pi over MIDI); false: the full reset and reboot messages still work, the way back from a stuck system |
| `lua.random_seed` | `0` | 0 to 999999 | what random numbers begin from (math.random: the arpeggiator's Random, Randomize, scripts): 0: new at each start, and the log says which; 1 to 999999: the same at each |
| `lua.live_reload` | `true` | `true` or `false` | load a user script again as soon as it is sent to SD:/lua/scripts over FTP (live coding: tools/live.py) |
| `lua.live_sync` | `0` | 0 to 64 | beats a script sent over FTP waits for: it loads at the next bar line, a whole multiple of these beats on tempo.lua's beat (4: a bar of 4/4); 0: at once |
| `lua.script_sysex_network` | `false` | `true` or `false` | also from network MIDI (RTP-MIDI, UDP) and OSC's /midi/raw: anyone on the network could then run code and store it on the card |
| `lua.restore_modules` | `false` | `true` or `false` | at boot, write the built-in modules missing from SD:/lua/ there (files that are there are kept) |
| `lua.late_note` | `100` | 0 to 10000 | ms a note on may wait while Lua is busy; later, it is skipped; 0: never; else at least 20 |
| `lua.watchdog_stop` | `1000` | 0 to 10000 | ms before the Lua code is stopped; 0: only by the hard stop (one pass of over 10 s, or a script that has not loaded after 10 s, is stopped whatever this is); else 100 at least |
| `lua.watchdog_reboot` | `0` | 0 to 3600 | s before the system reboots; 0: never |
| `lua.watchdog_hardware` | `15` | 0 to 15 | s the main loop may stop (a hang outside Lua), before the chip's watchdog restarts the Pi, as it does if no audio is written for 3 s; 0: off; else 5 at least. Read at boot |
| `lua.memory_limit` | `0` | 0 to 4096 | MB Lua may use; 0: all but 64 MB of the heap, about 190. Past it, a script gets "not enough memory", its garbage is freed and Lua goes on; one block (a table's values, a string) may be up to 16 MB |

## reset_button

Reset button: held, it resets the system in safe mode; held on while the SD card is read-only (boot.mode), it reboots so that it can be written.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `reset_button.pin` | not set | a GPIO pin, 1-27 | to ground; nil: none. Held down as the Pi is switched on, the boot is a safe one |
| `reset_button.hold` | `3000` | 100 to 60000 | ms it is held to reset |
| `reset_button.unlock_hold` | `10000` | 0 to 60000 | ms, with the SD card read-only: a reboot into boot.mode normal, for one boot; 0: never |

## midi_led

MIDI LED: flashes when a MIDI message comes in (not clock or active sensing).

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `midi_led.pin` | not set | a GPIO pin, 1-27 | nil: none. Lit all the while a recording is saved, as notes are not played then |
| `midi_led.flash` | `30` | 1 to 1000 | ms it stays lit after a message |
| `midi_led.active_low` | `false` | `true` or `false` | lit when the pin is low |
| `midi_led.board` | `true` | `true` or `false` | the Pi's own green LED flashes too; false: it stays dark |

## fault_led

Fault LED: lit a while after a Lua error, blinking in safe mode, lit while Lua is stopped.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `fault_led.pin` | not set | a GPIO pin, 1-27 | nil: none. Read at boot |
| `fault_led.hold` | `2000` | 0 to 600000 | ms it stays lit after a Lua error; 0: until a reset |
| `fault_led.active_low` | `false` | `true` or `false` | lit when the pin is low |
| `fault_led.board` | `true` | `true` or `false` | the Pi's own red LED: dark after the boot, blinking for any of these; false: it is left lit. Read at boot |

## tuning

Microtuning: a Scala scale and keyboard mapping, every TG.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `tuning.scale` | not set | a text | a Scala scale, e.g. "SD:/tuning/werckmeister3.scl"; nil: equal temperament |
| `tuning.keymap` | not set | a text | its Scala keyboard mapping (.kbm); nil: note 60 is the first degree, A4 (69) 440 Hz |
| `tuning.offset` | `0` | -2400 to 2400 | cents: moves every TG (master tune) |

## debug

Debugging.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `debug.log` | `"notice"` | `"off"`, `"error"`, `"warning"`, `"notice"`, `"debug"` | the log lines written: off (none, C++'s neither), error, warning, notice or debug |
| `debug.midi_dump` | `false` | `true` or `false` | each MIDI message in the log (not the clock or active sensing) |
| `debug.profile` | `false` | `true` or `false` | the longest audio chunk of each second in the log |
| `debug.demo` | `false` | `true` or `false` | at boot, play a C major scale until the first note on arrives, to check the sound with nothing plugged in (its scale, channel and step: modules.demo), and look for wiring faults (debug.pinsafe) |
| `debug.pinsafe` | not set | `true` or `false` | at boot, look for wiring faults and say what to do: on the displays, in the log, and in SD:/WIRING-REPORT.txt (the network, HDMI and the power too); nil: when the demo is on |
| `debug.walkthrough` | `false` | `true` or `false` | for new hardware: at boot, after pinsafe's look at the wiring, each knob, button, MIDI input, LED, display and the sound tried with you, step by step (docs/wiring.md); it can keep what it finds in this file, and turn itself off |

## modules

Module constants (the M.Name fields at the top of each module: lua-modules/ in the release), set before the start.

| Setting | Default | It may be | What it is |
|---|---|---|---|
| `modules` | `{}` |  | e.g. { pckeyboard = { Velocity = 90 }, cpuguard = { Slow = 0.7 } } |
