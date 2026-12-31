# The patch editor's files (JSON)

Use this reference to write a tool that exchanges performances or
individual parts with the patch editor. For opening, saving and moving
files as a player, follow the [patch editor guide](patch_editor.md#files).

The JSON fields use the same names and units as the
[Lua performance format](configuring.md#the-format). Add three fields
to identify the document: `format`, `kind` and `version`. A document
of kind `performance` can hold the complete setup. A document of kind
`tg` describes one tone generator (a part).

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
- `version` is 1. Optional fields can be added in version 1. Readers
  ignore fields they do not recognise and preserve them on export where
  possible. An incompatible format uses a higher version number, which
  older readers reject.
- `name` is the performance's name. One sent to the Pi over MIDI is called by it. For
  a file on the card, the file's name gives the name, as for any performance.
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

Put the voice itself in `voice_data` so the result sounds the same even
on a card with different banks. Use the
[voice table format](configuring.md#voices-as-tables). An embedded
DX7 voice uses bank 1, voice 1 as the starting point if you step to another
voice from the Pi's menu.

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

Missing TG fields use their defaults. A performance with missing TGs
leaves those parts off. Missing voice fields use INIT VOICE defaults.
Missing effects settings inherit from the destination Pi's
`minidexed.lua`, so the same file can have a different mix on two cards.

Editor exports and the Pi's **Export JSON** include the full effects
settings. When the Pi saves directly into a bank as `.json`, it writes
only the effects settings that differ from the card's defaults, as it
does for `.lua` performances.

A value that isn't valid is warned of and its default used. A number past
its range is kept to the range. MiniDexed and the editor check values the
same way and word the warnings the same: `tg[2].pan (kept to its range)`.
An effect's parameter takes what the Pi's effects take: a switch `true`,
`false`, `"on"`, `"off"` or a number; a choice its name (in any case) or
its number from 0; a number past its range is kept to it without a
warning. One that is none of these is warned of as `effects.reverb.type:
not an effect parameter, or not a value of it: ignored`.

The editor and the Pi pass through unrecognised values, such as a
script's wave, when you export them without editing those fields.
Keep the original file if you are moving between releases.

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
- DX7 bank… (header) writes 32 voices put together there as a DX7 bank. A DX7
  file can't hold the extension, a script's algorithm, or what the TG adds (its
  filter, overdrive, detune, ...), so the editor lists what an export leaves out
  and asks first. An operator that is off has level 0 in it.
