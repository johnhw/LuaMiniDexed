import { parse } from './expr.js';

// How values are shown, by the format names the schema and the layout
// give (the Pi's menus' formats: src/lua/menu/layout.lua, M.Format).
// format(value, get) is the text; get(path) is another value of the same
// group (an operator's mode, for its frequency), whose changes the slider
// is told of through the layout's depends.

// The DX7's note names from A-1 (the break point's 0); C3 is 39
const DX7Notes = [];
{
	const n = ['A', 'A#', 'B', 'C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#'];
	for (let i = 0; i <= 99; i++) DX7Notes[i] = n[i % 12] + Math.floor((i + 9) / 12 - 1);
}
const DX7C3 = 39;
// A MIDI note as the performances count it (C3 is 60)
const MIDINotes = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
// What is typed where a format shows another quantity than its value: "351 ms" or "0.4 s", "500 Hz", "C4". A format's typed(text,
// value) is the value of it, and a number alone is in ms or Hz, as shown; "*2" is twice as long, or an octave up. Throws as parse does
const TypedTime = (text, v) => 99 / 4 * Math.log10(Math.max(parse(text.replace(/([\d.)])\s*s\s*$/i, '$1k'), 10 ** (v * 4 / 99), 'ms'), 1e-9));
const TypedPitch = (text, v) => 69 + 12 * Math.log2(Math.max(parse(text, 440 * 2 ** ((v - 69) / 12), 'Hz'), 1e-9) / 440);
function typedNote(text, v) {
	const m = /^\s*([A-G]#?)\s*(-?\d)\s*$/i.exec(text);
	return m ? MIDINotes.indexOf(m[1].toUpperCase()) + 12 * (+m[2] + 2) : parse(text, v);
}
const FixedMultiplier = [1, 10, 100, 1000];

export const Formats = {
	pan: v => v === 64 ? 'C' : v < 64 ? `L ${64 - v}` : `R ${v - 64}`,
	breakpoint: v => DX7Notes[v] ?? String(v),
	transpose: v => DX7Notes[v + DX7C3] ?? String(v),		// (-24..24: 0 is C3)
	time: v => {		// (kinds.lua's: 0 to 99 is 1 ms to 10 s)
		const ms = 10 ** (v * 4 / 99);
		return ms < 9.95 ? `${ms.toFixed(1)} ms` : ms < 999.5 ? `${ms.toFixed(0)} ms` : `${(ms / 1000).toFixed(1)} s`;
	},
	// (kinds.lua's: of a key's number)
	pitch: v => {
		const hz = 440 * 2 ** ((v - 69) / 12);
		return hz < 99.5 ? `${hz.toFixed(1)} Hz` : hz < 999.5 ? `${hz.toFixed(0)} Hz` : `${(hz / 1000).toFixed(1)} kHz`;
	},
	side: v => (v === 0 ? 'C' : `${v < 0 ? 'L' : 'R'}${Math.abs(v)}`),
	note: v => MIDINotes[v % 12] + (Math.floor(v / 12) - 2),
	polyphony: v => v === 0 ? 'default' : String(v),
	tempo: v => v === 0 ? 'not set' : `${(+v).toFixed(1)} bpm`,	// (0: the Pi's own tempo is kept)
	every: v => v === 1 ? 'all' : `1 in ${v}`,
	// an operator's frequency: its ratio, or its fixed frequency
	op_coarse: (v, get) => get('mode') === 'fixed' ? `×${FixedMultiplier[v % 4]}`
		: v === 0 ? '0.50' : `${v}.00`,
	op_fine: (v, get) => {
		const coarse = get('coarse');
		if (get('mode') === 'fixed') return `${(FixedMultiplier[coarse % 4] * 1.023293 ** v + 1e-9).toFixed(3)} Hz`;
		return ((coarse === 0 ? 0.5 : coarse) * (1 + v / 100) + 1e-9).toFixed(2);
	},
};

Object.assign(Formats.time, { typed: TypedTime, units: true });
Object.assign(Formats.pitch, { typed: TypedPitch, units: true });
Formats.note.typed = typedNote;

// A number of a synth's description as the Pi's menus write it (kinds.lua's number_text): by its scale; the word it has for its
// least or its most; a distance to both sides of none with its sign; its unit whole. undefined: the number alone is that
const Cents = v => {
	const key = Math.floor(v + 0.5), cents = Math.floor((v - key) * 100 + 0.5);
	return Formats.note(key) + (cents ? ` ${cents > 0 ? '+' : ''}${cents}` : '');
};
const Scales = { time: Formats.time, pitch: Formats.pitch, pan: Formats.side, note: Cents, breakpoint: v => Cents(v + 21) };
const Units = { ct: ['cent', 'cents'], st: ['semitone', 'semitones'] };
export function rowText(row) {
	if (row.min === undefined || !(row.scale || row.least || row.most || row.unit)) return undefined;
	const both = ['st', 'ct', 'dB'].includes(row.unit) && row.min < 0 && row.max > 0;
	const like = row.scale === 'note' ? Formats.note : Scales[row.scale];
	return Object.assign(v => {
		if (row.least && v <= row.min) return row.least;
		if (row.most && v >= row.max) return row.most;
		if (row.scale) return Scales[row.scale](v);
		const text = (both && v > 0 ? '+' : '') + Math.round(v * 1000) / 1000;
		if (!row.unit) return text;
		if (row.unit === '%') return `${text}%`;
		return `${text} ${Units[row.unit]?.[Math.abs(v) === 1 ? 0 : 1] ?? row.unit}`;
	}, { typed: like?.typed, units: like?.units });
}
// What a distance in its values counts in
export const distance = row => row.unit ?? (row.scale === 'pitch' || row.scale === 'note' ? 'st' : undefined);

// The other values each format reads (get), for the layout's depends
export const Depends = {
	op_coarse: ['mode'],
	op_fine: ['mode', 'coarse'],
};
