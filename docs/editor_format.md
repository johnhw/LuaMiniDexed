# The patch editor's files (JSON)

The patch editor ([`patch_editor/`](../patch_editor/)) and MiniDexed exchange performances and
single TGs as JSON files. A file is a performance file's table
([configuring.md, Performances](configuring.md#performances)), written as
JSON, with three fields first. The fields, their names, units and nesting
are the performance file's, so everything that page says about a setting
holds here too.

MiniDexed's own format stays the Lua performance file. JSON is for moving
performances between the editor and the Pi, and for other programs to
write.

## A performance

```json
{
	"format": "minidexed",
	"kind": "performance",
	"version": 1,
	"name": "Layered Pad",
	"tempo": 120,
	"effects": { "reverb": { "size": 0.8 }, "delay": { "level": 0.3 } },
	"tg": [
		{
			"channel": 1,
			"pan": 40,
			"voice_data": {
				"name": "E.PIANO 1",
				"algorithm": 5,
				"ops": [ { "rates": [96, 25, 25, 67], "wave": "W5" }, {}, {}, {}, {}, {} ]
			}
		}
	]
}
```

- `format` is always `"minidexed"`.
- `kind` is `"performance"` (the TGs, the effects and the performance's
  own settings) or `"tg"` (one TG).
- `version` is 1. A later version adds fields only, which version 1 readers
  ignore. A change that older readers can't follow raises the version, and
  both MiniDexed and the editor refuse a version newer than they know.
- `name` is the performance's name. On the Pi the file's name gives the
  name, as for any performance.
- `tg` is a list of TGs, TG 1 first. Each TG holds its settings
  (`channel`, `volume`, `pan`, `pitch_bend`, `portamento`, `response`, ...)
  and its voice in `voice_data`.
- `effects`, `tempo`, `midi_thru`, `load_scripts`: as in a performance file.
- `mod` (the modulation matrix), `gamepad` (game controller bindings) and
  `scripts` (what scripts save) are kept as they are. The editor doesn't edit
  them but writes them back unchanged. So it does the TGs past its eight.

## A TG

The TG's settings and `voice_data`, at the top level:

```json
{
	"format": "minidexed",
	"kind": "tg",
	"version": 1,
	"channel": 2,
	"detune": -7,
	"voice_data": { "name": "STRINGS 1", "algorithm": 2 }
}
```

## The voice

`voice_data` is always a voice table ([configuring.md, Voices as
tables](configuring.md#voices-as-tables)): never a bank and number, which
only the Pi could look up, and another Pi would find another voice at. A file
carries its voices. So a TG loaded from one is at bank 1, voice 1: a step of its
Voice item goes on from there.

- The operators are a list of six, OP1 first.
- Each operator's extension is in its table: `wave` and the wave's
  parameters, `amount_velocity`, `tx81z`, `eg_shift`, `key_curve`; the
  voice's own (`random_pitch`, `pitch_eg_range`, `pitch_eg_velocity`) are
  at the voice table's top.
- Whether an operator plays is its `on` flag.
- So a TG in a file has no `bank`, `voice`, `ops` or `ops_on`; MiniDexed
  still reads them if a file written by hand has them.
- `tx81z` with `"mode": "dx7"`, or no `tx81z` at all, is the DX7's own
  frequency. A `tx81z` with no `mode` is `"ratio"`.

A TG that plays [another synth](configuring.md#other-synths) says so in `synth`, and has its voice in `core`, under the
synth's name, as in a performance file: `{ "synth": "square", "core": { "square": { "voice_data": { "name": "Pluck", "decay": 45 } } } }`.
What the voice leaves out has that synth's default.

In JSON every key is text. A whole number (`"3"`, `"0"`, `"-1"`) is one again as MiniDexed reads
it; a script that keeps other numbers as keys gets them back as text, and text that is a number as
a number.

## What a file may leave out

As in a performance file, a field left out has its default, and so does a
TG left out. INIT VOICE gives what a voice table leaves out. An effect's
parameter left out is different: it takes the value the Pi's *settings*
give it (`reverb`, `delay`, `eq` and the other effects' sections of
`minidexed.lua`), not the engine's default, so the same file can sound
different on two Pis. The editor writes every setting of every TG, and
every effect's parameter, so its files are easy to read and to compare,
and play the same on any Pi. MiniDexed writes only what
differs from the defaults, but every effect's parameter in what it sends the
editor or exports. (A performance that it saves as `.json` has only the effects that differ
from its settings, as its `.lua` ones do.)

A value that isn't valid is warned of and its default used. A number past
its range is kept to the range. MiniDexed and the editor check values the
same way and word the warnings the same: `tg[2].pan (kept to its range)`.
An effect's parameter takes what the Pi's effects take: a switch `true`,
`false`, `"on"`, `"off"` or a number; a choice its name (in any case) or
its number from 0; a number past its range is kept to it without a
warning. One that is none of these is warned of as `effects.reverb.type:
not an effect parameter, or not a value of it: ignored`.

Nothing of such a file is lost: what isn't understood (a newer version's setting, a
script's wave) is written again as it was, unless that value was changed
since. Both the editor and the Pi do so.

## On the Pi

- A `.json` file in a performance bank (`SD:/performance/001_Bank/000003_Pad.json`)
  is listed and loads like a `.lua` one. Saving it writes JSON again.
- Performance → Save → Export JSON writes the current performance to
  `SD:/export/BANK_NUMBER_NAME.json`.
- On the console:
  - `perf export PATH` writes the performance; `perf export PATH 3` writes
    TG 3 as a TG file.
  - `perf import PATH` applies a performance file, `.lua` or `.json`;
    `perf import PATH 3` puts a TG file into TG 3. Neither changes the
    current performance's file: save to keep the result.

## In the editor

- **Performance (header):** Import… reads a performance file. Export…
  writes one.
- **A TG's tab:**
  - Import… reads a TG file, or a DX7 file (`.syx`, a voice or a bank).
  - Export TG… writes a TG file.
  - Export voice… writes a DX7 single voice dump.
- Export bank… (header) writes the eight TGs' voices as a DX7 bank. A DX7
  file can't hold the extension or a script's algorithm, so the editor lists
  what an export leaves out and asks first.
