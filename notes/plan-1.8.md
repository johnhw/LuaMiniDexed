# The plan for lua-1.8

> **Read it** before you begin anything for lua-1.8.
> **State:** a plan, agreed with the user on 31 December 2026. **Nothing of it is begun, and nothing is before the user says so.** No date: it is done when it is done.
> **In short:** features and new synths both. Sharing comes first among the features. The new synths follow the DX7's pattern. One kernel with everything is the default if a Pi 4 starts in 1.5 s with it; the DX7-only kernel is
> released as well. Every synth but the DX7 is marked experimental. The mends that wait are in [`open.md`](open.md).

## In order

| | What | Size |
|---|---|---|
| 1 | **Mends** left from lua-1.7: the parts "For lua-1.8" of [`open.md`](open.md) | small to medium |
| 2 | **Small features:** Init Voice for the DX7, tap tempo, a TG's mute and solo, mono note priority (the default as it is), the performance that plays added to the set list | small |
| 3 | **Sharing** ([below](#sharing)) | medium to large |
| 4 | **Real DX7s** ([below](#real-dx7s)) | medium |
| 5 | **Modulation:** an LFO's rate and a route's depth as targets; the tempo that plays, by a CC; scripts' settings by a route; an operator's pitch that glides; 8 envelopes, not 4. Not 16 of everything | medium |
| 6 | **Virtual analogue** | medium to large |
| 7 | **Scripts:** metronome, Euclidean, scale, round-robin with a humaniser in it, phasing loops, a map of what MIDI comes in, a sound cue as a performance loads | small each |
| 8 | **Frohdes** (no longer on hold): the plan in [`synthcores.md`](synthcores.md), on a newer commit of theirs. It is GPL 3 only, and so is a kernel with it | large |
| 9 | **The sampler** plays WAV files, a folder of them as a kit, and what was just recorded | medium |
| 10 | **A piano,** the commuted one of Faust's STK, as an experiment. A good piano to play is a free soundfont in the sampler | medium |
| 11 | **Tails:** echoes and reverb ring on across a change of performance. Not held notes | medium |
| 12 | **Granular,** our own: C++ starts and mixes the grains, Lua says which | large |
| 13 | **Drums,** if all goes well | medium to large |
| 14 | **The everything kernel, measured,** with all the synths in ([below](#the-kernels)) | small, then as it turns out |
| 15 | **The showcase:** some eight performances and a script. Last, as it shows the rest | medium |

**Hardware,** whenever the parts are there: the Surenoo SOC1602G; analogue inputs (ADS1115, MCP3008); an I2C encoder and a ring of LEDs; pin expanders (MCP23017); touch pads (MPR121). A decent range, though not all of it is tried: the docs say which is not.

**Not in it:** an organ (the DX7 makes a good one), held notes over a change of performance, a modelled grand piano.

## The new synths follow the DX7

This is an instrument with a DX7 at its root, and what we build ourselves should feel so, even if that makes an unusual analogue synth (the user, 31 December 2026). Where it makes sense:

- the DX7's envelopes, four rates and four levels ([`dx7notes.h`](../src/audio/dx7notes.h), which the pad has), not ADSR;
- its scaling by key and by velocity, for level and for rate, and its LFO with delay and key sync;
- one source moving another's pitch, with a sine among the waves;
- its names and its ranges (0 to 99) for what is the same thing, as [`ui-design.md`](ui-design.md) says, and its order of menus.

Not where it would harm: a soundfont brings its own envelopes, and a synth of somebody else's keeps what makes its sound.

## Sharing

1. **A controller file** for each keyboard says what is on it, by plain names: CC 20 is knob 1, CC 40 is fader 1. It is used by itself when that device is plugged in (known by its USB name; for the DIN input, chosen in a setting). Made on the box from what was learnt.
2. **One table on the box** says what the names do: knobs 1 to 8 are macros 1 to 8, until it is changed. A file may also point at a target itself. What the owner has learnt goes before all. No more machinery than that.
3. **The sounds we supply get macros** that mean the same in each: 1 brighter, 2 longer, and so on. Without them a knob does nothing.
4. **Values go back to the controller,** so that rings of LEDs and motor faders are right after a load. The example [`feedback.lua`](../examples/scripts/feedback.lua) is a beginning.
5. **A pack** is an ordinary zip with the card's own folders and a README: the same by GitHub, mail, a stick or a forum.
6. **A hot stick:** plugged in, its sounds, voices and controller files are there at once, played from the stick, with nothing copied. *Install* copies them, over nothing that is there. A script on it runs only after a yes.
7. **A repository on GitHub,** begun with ten good packs of ours.

## Real DX7s

What there is: the box takes voices, banks and parameter changes from a DX7, and answers requests as a DX7 would ([SysEx](../docs/configuring.md#sysex)). What there is not: it asks for nothing and sends nothing by itself.

1. **Send** a voice or a bank to an instrument on a MIDI port, from the menus; with what the instrument cannot hold said first (waves, filter, an operator that is off).
2. **Get** the voice or the bank: asked for by the dump request, and, for an instrument that does not answer, "send it from the DX7 now".
3. **Find** what is on the ports. A DX7 is older than the Identity Request, so it is known by its answer to a dump request on each of the 16 channels, or by its own Yamaha messages as it is played. A TX816 is then eight voices on eight channels.
4. **Live:** an edit on the box or in the editor moves the DX7's voice too, and the other way round, without a loop between them.

To find out first: which models answer a request, and what each must have switched on (memory protection, SYS INFO). No real one has been tried, as far as the notes say.

## The kernels

- With all synths in, `KERNEL_MAX_SIZE` has to be raised (five were over it on 28 December 2026).
- **The limit:** the start-up performance applied within 1.5 s on a Pi 4, by the `boot` command. (Some 4 s before it are the firmware's.) If that is not met: packs of synths, a kernel each.
- The memory and the start on a Pi 1, 2, 3 and Zero 2 are looked at too: the small ones may keep the DX7 alone.
- The DX7-only kernel keeps lua-1.7's limit of 1 s.
- **Experimental** means that a saved sound may change in a later release. The SID and the sampler are the most solid; the mark goes when one has earned it.
