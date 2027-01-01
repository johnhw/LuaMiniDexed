# The plan for lua-1.8

> **Read it** before you begin anything for lua-1.8.
> **State:** a plan, agreed with the user on 31 December 2026. **Begun the same day, one numbered stage after the other.** Stages 1 to 23, A to E and 30's first five mends are done; [what is left](#what-is-left-in-order), to 35, goes on. What the user hears and decides is in [`open.md`](open.md). No date.
> **In short:** features and new synths both. Sharing comes first among the features. The new synths follow the DX7's pattern. One kernel with everything is the default if a Pi 4 starts in 1.5 s with it; the DX7-only kernel is
> released as well. Every synth but the DX7 is marked experimental. The mends that wait are in [`open.md`](open.md).

## What is left, in order

The first five were put before the rest by the user on 1 January 2027: what was awkward in making stages 1 to 15, and makes the work after it quicker or safer. They were done the same day.

| | What | Size |
|---|---|---|
| A | Done: **medium's rows in four lanes at once** ([`testing.md`](testing.md#the-tranches)), some 15 minutes where they took 28, and it says which rows were slow. The Pi's own rows take all of that: less needs fewer or quicker tests there | |
| B | Done: **the order of a synth's parameters is checked** ([`corecheck.lua`](../tools/corecheck.lua)) | |
| C | Done: **a parameter's name is written once,** in the Lua; `params.h` is made of it at each build ([`guide.md`](../src/cores/guide.md#the-voice)) | |
| D | Done: **the DX7's speed before and after, by one command:** [`dx7speed.py`](../tests/hw/dx7speed.py). Eight minutes with both kernels to build | |
| E | Done: **the WAV files as voice banks in one module,** [`samplefiles.lua`](../src/lua/samplefiles.lua) | |
| 16 | Done: SFZ files, [below](#sfz-files) | medium |
| 17 | Nine known faults ([`open.md`](open.md#for-lua-18-nine-known-faults)): **done** | small each, but for the first |
| 18 | Done, but for a release's run of the script: **the release's two kernels:** one with all the synths, one with the DX7 alone ([below](#the-licence-of-a-kernel)), by [`package-release.sh`](../tools/package-release.sh), and the card's showcase to suit | small |
| 19 | Done: **a kernel without the electric piano is under "version 3 or later"** again ([below](#the-licence-of-a-kernel)) | small to medium |
| 20 | Done: **the HDMI screen's large fonts from the card,** beside the built-in ones, by name (`SD:/fonts`), and chosen in the menus for the stage display. The small text keeps its one font | small |
| 21 | Done: **the patch editor:** files dropped anywhere on the page are imported, each as its Import takes it, for the TG shown or the one whose tab they are dropped on ([`drop.js`](../patch_editor/site/js/drop.js)); a WAV or a font is named in the voice, and the page says where on the card it goes (it is not heard in the page). The card's showcase and its start-up performance can be picked there. The bank of 32, the name kept and the number told were in 1.7 | medium |
| 22 | Done: **a search through all menus** (Ctrl+F in a list on the HDMI screen: [`menu/find.lua`](../src/lua/menu/find.lua)), by words in any order of an item, its menu or what it sets; Enter highlights it there. A setting that is only in the file is found too: Enter says its value, and that it is in `minidexed.lua` | medium |
| 23 | Done: **tidying** ([`open.md`](open.md#for-lua-18-tidying)), and `BUILD` and `MANIFEST` taken out | medium to large |
| 24 | **Two things from the menus' graph** ([`ui-graph.md`](ui-graph.md#recommendations)): what can do nothing now is not in the menus (Filter Pos and Found when empty, banks with no performance, Delete on the first performance); and a save is offered before the restart that unlocks the card | small each |
| 25 | **Drums that hit:** up to 16 sounds, layered on a key, with decays of their own for pitch, filter and volume, and their curves ([below](#drums-that-hit)) | medium to large |
| 26 | **Edit Voice near the top of a TG's menu,** right after Voice, Bank, Library and Synth; and a synth's eight routes behind one item, *Routes* ([what it saves](ui-graph.md#recommendations)) | small |
| 27 | **Grains of what another TG plays,** live, with feedback and a freeze ([below](#grains-of-another-tg)); and **Drone,** a switch of any TG's, whatever its synth. After the drums | medium |
| 28 | **What the user heard** on 1 January 2027, [below](#what-the-user-heard): the piano out of builds, the showcase, the grains no draft. The piano with stage 18, the rest after 25 and 29 | small to medium |
| 29 | **The analogue synth thicker and brighter** ([below](#the-analogue-synth-thicker-and-brighter)) | medium |
| 30 | **The user interface, by its guide** ([`open.md`](open.md#for-lua-18-the-user-interface)): fifteen mends, the small slips, and the guide's own text. 1 to 5 first; 12 before any synth stops being a draft | medium, most parts small |
| 31 | **What the made-up users met** in the review of 1 January 2027 ([`open.md`](open.md#for-lua-18-what-the-made-up-users-met)): packs with their samples, the set list after an update, memory left for the synths, the console's `menu`; and smaller ones | medium, most parts small |
| 32 | **The live page reaches a Pi without a MIDI port of the computer's:** over the network, Bluetooth and a USB serial cable ([below](#the-live-pages-ways-to-a-pi)). The user's wish of 1 January 2027 | medium to large |
| 33 | **A review of the users' docs** (the user, 1 January 2027), after all the others: can a user find and use each feature that there is? Are the documents clear, complete, consistent and literate? | medium |
| 34 | **A code review of the oldest parts** (the user, 1 January 2027): the oldest fifth or so of our code, by the age of its lines in git (not the upstream code: Circle, LuaJIT, the cores' own) | medium to large |
| 35 | **A full bug hunt** (the user, 1 January 2027), last, over all of it | large |

Not in it: `ini2lua.py` converting pan and sends (the user: "ignore for now"). `full` is run when the rest is done, not before.

## In order

| | What | Size |
|---|---|---|
| 1 | **Mends** left from lua-1.7: the parts "For lua-1.8" of [`open.md`](open.md) | small to medium |
| 2 | **Small features:** Init Voice for the DX7, tap tempo, a TG's mute and solo, mono note priority (the default as it is), the performance that plays added to the set list, a recording's drive by its name ([below](#a-drive-by-its-name)) | small |
| 3 | **Sharing** ([below](#sharing)) | medium to large |
| 4 | **Real DX7s:** voices and banks to one and from one ([below](#real-dx7s)) | small to medium |
| 5 | **Modulation:** an LFO's rate and a route's depth as targets; the tempo that plays, by a CC; scripts' settings by a route; an operator's pitch that glides; 8 envelopes, not 4. Not 16 of everything | medium |
| 6 | **Virtual analogue** | medium to large |
| 7 | **Scripts:** metronome, Euclidean, scale, round-robin with a humaniser in it, phasing loops, a map of what MIDI comes in, a sound cue as a performance loads | small each |
| 8 | **Frodhes,** as the core `epiano` ([`synthcores.md`](synthcores.md#the-first-an-electric-piano-after-frodhes)). It is GPL 3 only, and so is a kernel with it | large |
| 9 | **The sampler** plays WAV files, a folder of them as a kit, and what was just recorded | medium |
| 10 | **A piano,** the commuted one of Faust's STK, as an experiment. A good piano to play is a free soundfont in the sampler | medium |
| 11 | **Tails:** echoes and reverb ring on across a change of performance. Not held notes | medium |
| 12 | **Granular,** our own: C++ starts and mixes the grains, Lua says which | large |
| 13 | **Drums,** if all goes well | medium to large |
| 14 | **The everything kernel, measured,** with all the synths in ([below](#the-kernels)) | small, then as it turns out |
| 15 | **The showcase:** some eight performances and a script. Last, as it shows the rest | medium |
| 16 | **SFZ files** in the sampler, with round robin ([below](#sfz-files); the user, 1 January 2027) | medium |
| 17 | **Nine known faults** ([`open.md`](open.md#for-lua-18-nine-known-faults); the user, 1 January 2027) | small each, but for the first |

**Hardware,** whenever the parts are there: the Surenoo SOC1602G; analogue inputs (ADS1115, MCP3008); an I2C encoder and a ring of LEDs; pin expanders (MCP23017); touch pads (MPR121). A decent range, though not all of it is tried: the docs say which is not.

**Not in it:** an organ (the DX7 makes a good one), held notes over a change of performance, a modelled grand piano.

## The new synths follow the DX7

This is an instrument with a DX7 at its root, and what we build ourselves should feel so, even if that makes an unusual analogue synth (the user, 31 December 2026). Where it makes sense:

- the DX7's envelopes, four rates and four levels ([`dx7notes.h`](../src/audio/dx7notes.h), which the pad has), not ADSR;
- its scaling by key and by velocity, for level and for rate, and its LFO with delay and key sync;
- one source moving another's pitch, with a sine among the waves;
- its names and its ranges (0 to 99) for what is the same thing, as [`ui-design.md`](ui-design.md) says, and its order of menus.

Not where it would harm: a soundfont brings its own envelopes, and a synth of somebody else's keeps what makes its sound.

**Stage 6, the analogue synth,** is [`analog`](../src/cores/analog/README.md), a draft until the user has heard it: why it is made so, and its cost, in [`engines.md`](engines.md#the-analogue-synth-srccoresanalog).

**Stage 7, the scripts,** are seven of the [examples](../examples/scripts/README.md). The metronome and the cue beep by themselves ([`click.lua`](../src/lua/click.lua)), so that they take no TG and no recording has them. Left out: Riley's way in `phasing`
(short cells, each repeated at will), and the humaniser on a sequence, which could make notes earlier too.

## A drive by its name

`record.target = "MYTAKES"`: the drive with that volume name, whichever of `USB:`, `USB2:` and `USB3:` it is (the user, 31 December 2026). Built in stage 2 (`storage.named`, Record → Drive); tried with two drives in QEMU, not yet on real ones. As drafted:

- a name has 11 characters at most, on FAT32 and exFAT alike, and capitals count for nothing: a longer one in the setting is said to be too long;
- not plugged in: refused, and why is said, as for `"USB:"` now; not another drive or the card without a word;
- two of one name: the first; the names of the drives are shown where one chooses the target in the menus.

## Sharing

1. **A controller file** for each keyboard says what is on it, by plain names: CC 20 is knob 1, CC 40 is fader 1. It is used by itself when that device is plugged in (known by its USB name; for the DIN input, chosen in a setting). Made on the box from what was learnt.
2. **One table on the box** says what the names do: knobs 1 to 8 are macros 1 to 8, until it is changed. A file may also point at a target itself. What the owner has learnt goes before all. No more machinery than that.
3. **Every performance without macros of its own has the same five:** Brighter, Longer, Reverb, Echo, Darker (`Standard` in [`modmatrix.lua`](../src/lua/modmatrix.lua)). Without them a knob does nothing. Made so, and not written into the supplied files, so that the user's own performances have them too. A new synth says in its description (`feel`) what brighter and longer are for it.
4. **Values go back to the controller,** so that rings of LEDs and motor faders are right after a load. The example [`feedback.lua`](../examples/scripts/feedback.lua) is a beginning.
5. **A pack** is an ordinary zip with the card's own folders and a README: the same by GitHub, mail, a stick or a forum.
6. **A hot stick:** plugged in, its sounds, voices and controller files are there at once, played from the stick, with nothing copied. *Install* copies them, over nothing that is there. A script on it runs only after a yes.
7. **A repository on GitHub,** begun with ten packs of ours: made, for the user to hear and publish.

## The licence of a kernel

Decided by the user on 1 January 2027. The kernel with all the synths has the electric piano, whose engine is under the GPL version 3 only, and so is that kernel: that is well. But who wants "version 3 or later" must be able to have it, with nothing of `epiano` in it:

- **The kernel:** `SYNTH_CORE="$(tools/synths.sh -o)"` leaves it out; the host test `licence` proves it.
- **The patch editor too:** its engine (`engine.wasm`) has every synth in it, so the one we ship is under version 3 only. `patch_editor/wasm/build.sh DIR` makes one with the synths of `SYNTH_CORE`.
- **The DX7-only kernel of the release** has nothing of it. Each kernel's licence is said in the release's notes and on the card.

## Real DX7s

What there is: the box takes voices, banks and parameter changes from a DX7, and answers requests as a DX7 would ([SysEx](../docs/configuring.md#sysex)). What there is not: it asks for nothing and sends nothing by itself.

Voices and banks both ways, as a basic function (the user, 31 December 2026):

1. **Send** a voice or a bank from the menus, to a MIDI port and a channel that one chooses; with what the instrument cannot hold said first (waves, filter, an operator that is off).
2. **Get** the voice or the bank: asked for by the dump request, and, if no answer comes, "send it from the DX7 now", which works already.

Not in it: finding out by itself what is plugged in, and edits that go both ways as they are made. They are not necessary.

**Untried with a real one,** as there is none to try it on: the docs say so. Tried with the test Pi's serial MIDI and a computer that answers as a DX7 would, both ways. Which models answer a request: the TX7's manual describes it; of the first DX7 Yamaha's papers do not say so, so "send it now" is as good a way as the request.

## The live page's ways to a Pi

Now: Web MIDI alone, so a port that the computer knows (a cable, or the Pi as a USB MIDI device, `usb.gadget`, which works). What a page in a browser may do, read up on 1 January 2027, not tried:

| Way | What it takes | In doubt |
|---|---|---|
| **Network** | a WebSocket server on the Pi that carries MIDI bytes; the page tries `minidexed.local` and those it knew, or an address is typed. **No page can search a network.** Chrome lets a page from https to `ws://` of a local name or address, and asks the user first | other browsers from https (from a file, or served by the Pi itself, it is allowed); any web page that a person on that network opens could ask for the same: so off until it is set, the page's `Origin` looked at, a password if `network.ftp_password`'s is to hold |
| **Bluetooth** | Web Bluetooth (Chrome, Edge; not Safari or Firefox) to our MIDI service; the browser shows its own list of what is near, which is the search | that the service is not on Chrome's blocklist; long SysEx through packets of 20 bytes and more; one central at a time |
| **USB serial** | Web Serial (Chrome, Edge, on a computer): a USB cable to the Pi's serial MIDI pins, as the real thing at 31250 baud, or faster if the Pi is set so | which adapters take 31250 |

One link for all in the page: what [`topi.js`](../patch_editor/site/js/topi.js) and [`midiin.js`](../patch_editor/site/js/midiin.js) have of Web MIDI behind an interface of two functions, send and received, and the three beside it. First each tried by itself in a page of ten lines, as the doubts decide.

## SFZ files

Done on 1 January 2027 ([what is played](../src/cores/sampler/README.md#sfz-files)). [`sfz.lua`](../src/cores/sampler/lua/sfz.lua) reads the text and writes a soundfont's tables, as for WAV files. What was to settle:

- **How large a set:** what the memory holds. It is refused as a soundfont is, before a sample is read.
- **The limit of 128 files** is a folder's alone. A set has what the format's 16 bits count: some 4000 regions.
- **FLAC and Ogg:** not read. The README has the two commands that convert a set; a decoder is for later, if it is asked for.
- **Not tried:** a large free set, on a Pi.

## Drums that hit

Asked for by the user on 1 January 2027, after hearing the kits: they lack punch, and the hats and cymbals are thin and metallic. Not begun. [`drums`](../src/cores/drums/README.md) is a draft, so its names may change for it.

**What it has now:** eight drums, and where two have a key only one plays; one rate (*Strike Rate*) for the pitch and the modulator together; a filter for the noise alone, which stands still; and every decay of one shape, a plain exponential.

- **Up to 16 sounds, and layers:** every sound that has the key plays, so a kick is a sub and a click, a snare its noise and the skin below. What the eight are now, a kit may be made of twice over.
  A hi-hat's open and closed still end each other (*Choke Group*), and a layer's sounds are struck and choked as one.
- **Three decays for each sound,** of pitch, filter and volume; no attack, sustain or release. The modulator's: with the pitch's as now, or a fourth, to be settled by ear. Tone and noise keep a volume decay each, unless layers make that needless: then a sound is simpler, and there are more of them.
- **The filter** moves with its decay (*Filter Depth*, down or up), and is for the whole sound, not the noise alone. Cheap: the one there is, its numbers new every 16 frames or fewer.
- **A curve for each decay,** and a fine one: from one that holds and then drops, through a straight line, to one that falls at once and has a long tail. The transient is made there, so its steps are to be small where it matters, and the time and the shape independent of each other.
  One way: `(exp(-c t) - exp(-c)) / (1 - exp(-c))`, t from 0 to 1, is a multiply and an add a step; c = 0 is the straight line.
- **The first millisecond:** an envelope has a new slope every 16 frames (0.33 ms) now. If a click needs it finer, then finer for the first few only.
- **The kits made anew** with these, and heard: the hats and cymbals fuller (more partials, or two layers), the kicks and snares with weight. Showcase 5, *Night Drive*, after them.

**To settle first:**

- **The cost.** A sound is 2.4 to 3.1 µs a block on a Pi 4, 6.5 to 7 with the modulator; layers are two or three a stroke. Measured with a beat and with every key at once, and what gives way when there is no room (the quietest layer first).
- **The menus.** The drums are the farthest of any synth already: 23 items a drum, 18.2 actions to one on average ([`ui-graph.md`](ui-graph.md#what-it-found)). Sixteen with some 28 need a better way in: a sound chosen by playing its key, its items in Pitch, Filter, Volume and Noise. In the editor, the curves drawn.
- **How many numbers:** some 450 a TG, from 190. What that does to a performance's file (only what is not the default is written), the matrix's list of targets, and the time to load.
- **Whether the DX7's rates stay** for the decays, or milliseconds: times are plainer where a curve has its own number.

## Grains of another TG

Asked for by the user on 1 January 2027; not begun. [`grain`](../src/cores/grain/README.md) stays a synth that is played: **no effect slot for it** (the user's word). Worked out by reading, nothing tried.

- **A source beside File and Shape:** TG 1 to 32. It is one more kind of clip: the last ten seconds or so of that TG, written round and round. In mono at first: 1 MB. The whole mix as a source may follow by the same way.
- **One chunk late.** TGs are computed side by side on several cores, so a grain reads only what was finished in the chunk before: 3 to 5 ms, and no TG waits for another.
- **Taken before the TG's volume,** so the original can be turned down and its grains stay.
- **Position** is then how long ago, *Spray* how far about it, and *Scan* as now. **Freeze** stops the writing; a pedal, a button or the matrix can do it.
- **Both on one channel, with Key Track 0:** each note brings its own cloud. On two channels: one is played, the other shapes it.
- **Feedback:** a grain TG may be its own source, or two may be each other's, and an amount says how much of its own sound goes back into what is written. Always through a soft limit in the loop, and a filter of the lows that would pile up, so that it can be turned up and played, never run away.
- **Drone, for every synth:** a switch in a TG's menu that holds the notes played until they are played again or it is turned off, and that a performance keeps, so that a cloud or a pad sounds with no key down. It is the host's, not the grain's. A script does it now ([`playing_together.md`](../docs/playing_together.md#a-drone)), on a TG whose channel is off; that TG's drone outlives a visitor's All Notes Off, and the switch's should too. A performance that is loaded with it on waits for a key: loading makes no sound by itself (the user, 1 January 2027).

**To settle first:**

- Grains above their pitch, or any near the newest sound, run into the place being written: they begin far enough back for their length and speed, or they click.
- A source is a TG's number: Take TGs, the undo of it and the editor's copying of a TG must carry it along. What a source that is the TG itself, or a TG that is not there, means in a file.
- What ends a drone: Panic surely; and how it goes with the pedals, mono and Unison.
- The cost: the grains' is known (some 0.6 µs each), the copying of a TG's sound is to be measured, with as many sources as there may be.

## What the user heard

On 1 January 2027, from recordings, and the grains and the analogue synth played live. Not begun.

- **`retro` ("fantastic"), `epiano` ("great"), Longer:** nothing to the sound. **Brighter** is "subtle if present at all" on some voices: stage 30.
- **`grain`: "sounds good live, I think it's ready".** So no draft, once its names, ranges and defaults are looked at once more: they are promises then. Before that, whether [live grains](#grains-of-another-tg) change any of them.
- **`drums`:** [Drums that hit](#drums-that-hit). **`analog`:** [the next part](#the-analogue-synth-thicker-and-brighter).
- **`piano`: "probably not good enough to keep as a regular kernel".** Done: it stays in the repository, marked experimental ("by name only" in its `core.mk`), and is in no build that does not ask for it by name, nor in the editor or the users' lists. Its own tests go on, so that it does not rot.
- **The showcase:**

  | | To do |
  |---|---|
  | 1 Two Hands, 2 Four Knobs | thicker unison to show it off; the strings of 1 are a bit thin |
  | 3 Beyond FM | thicker, and its heavy vibrato gone. Most likely the mod wheel's, by reading: the phrase takes it to 127 to open the waves, and it is the DX7's vibrato too. `mod_wheel = { pitch = false }` in its TGs, then listen, and only then touch the detuning. 5, 6 and 8 may have the same |
  | 4 Falling Steps | more bass under the lead, and soft chords |
  | 5 Night Drive | the new drums |
  | 6 Frozen Voices | more reverb |

- **Not heard yet:** the packs, and the seven new scripts.

## The analogue synth, thicker and brighter

The user, who has played it: "still a bit disappointing ... feels thin and slightly dull". Not begun. Found by reading, to be proved by ear and by measuring, one thing at a time:

- **Dull: the factory voices are dark.** Their filters are low and steep: Saw Lead's stands at 92, which is 1.7 kHz at middle C, with 24 dB an octave above it, and opens with nothing but the wheel; Warm Pad's at 74, 590 Hz. **First of all, the voices:** most of them opened, and moved by EG 1 and velocity.
  If they are then bright enough, the engine is not to blame.
- **Dull: the waves' own top.** A polyBLEP rounds the corners, which takes some off the highest octave. To be measured against an ideal saw; if it is more than a dB or two at 10 kHz, mended by a gentle lift after the mix.
- **Thin: it is in mono.** Seven Saws has all seven in the middle. Left out when it was made, for the filter would cost twice. To be tried: a stack's waves to both sides and two filters, only in voices with a *Width* above 0; or cheaper, each note whole at a place of its own.
- **Thin: two oscillators, and no sub.** A voice with both busy has no bottom. A sub-oscillator (a square or a sine, one or two octaves down) costs little beside a stack.
- **Thin: the resonance takes the bass away,** and only half of it is given back. All of it, or a number for how much.
- **Clean: the filter bends only what goes in.** A bend in the loop or between its stages is what makes an old filter thick when driven. One more `x - 4/27 x^3` in the loop first, its cost measured, before a tanh in each stage.
- **Level:** whether it is simply quieter than the DX7 beside it, which is heard as thin. Measured first, as it costs nothing.

**How it is judged:** the same phrases on the old and the new, at the same loudness, for the user to hear; and against the pad's and retro's saws. **The cost now:** 2.8 to 4.1 µs a note a block for most voices, 8.4 for the largest stack; what is not used costs nothing.
It is a draft, so its voices and names may change.

## The kernels

- **Measured on 1 January 2027, with all eleven synths in (stage 14): one kernel is enough, there is no need of packs.**

  | | The DX7 and one more | All eleven | The limit |
  |---|---|---|---|
  | size with static data, Pi 4 | 5.9 MB | 7.8 MB | 8.4 MB (`KERNEL_MAX_SIZE` 8) |
  | the same, Pi 1, Pi 2, Pi 3 | | 6.7, 6.8, 7.8 MB | 8.4 MB |
  | the start-up performance applied, Pi 4 (`boot`) | 1.08 s | 1.17 s | 1.5 s |
  | Lua's memory, Pi 4 | | 6.5 MB | |
  | the heap left, Pi 4 | | 900 MB | |

  32 TGs, each synth on about three of them: changed over in 85 ms, their sounds ready half a second later, and with 16 keys down on every TG 1,230 us of the 2,666 there are. Not tried on a real Pi 1, 2, 3 or Zero 2.
- It has room for one or two synths more, not for five (half a MB is left).
- **The limit:** the start-up performance applied within 1.5 s on a Pi 4, by the `boot` command. (Some 4 s before it are the firmware's.) If that is not met: packs of synths, a kernel each.
- The memory and the start on a Pi 1, 2, 3 and Zero 2 are looked at too: the small ones may keep the DX7 alone.
- The DX7-only kernel keeps lua-1.7's limit of 1 s.
- **Experimental** means that a saved sound may change in a later release. The SID and the sampler are the most solid; the mark goes when one has earned it.
