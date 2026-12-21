// keys.js: the PC keyboard as a piano of two octaves and more, as trackers
// have it (by the keys' places, whatever the layout): the Z row is the
// lower octave's white keys and the A row its black ones; the Q row the
// upper octave's white keys and the digits its black ones.
//
//    2 3   5 6 7   9 0   =          C# D#   F# G# A#   C# D#   F#
//   Q W E R T Y U I O P [ ]        C  D  E  F  G  A  B  C  D  E  F  G
//    S D   G H J   L ;              C# D#   F# G# A#   C# D#
//   Z X C V B N M , . /            C  D  E  F  G  A  B  C  D  E
//
// Left and Right (or the keypad's / and *): an octave down and up; Down
// and Up: the velocity (not while a slider or a menu has the focus: they
// are its). Space, held: the
// sustain pedal. Shift+Left and Shift+Right, held: the pitch bend, all the
// way down or up; Shift+Down and Shift+Up: the mod wheel a step. Esc: the
// panic (every note off, the controllers at rest). Keys typed
// into a text box, with Ctrl, Alt or Meta, or that a focused slider takes
// (its digits), are not notes.
//
//   const k = pcKeyboard({ down(note, velocity), up(note), changed(),
//                          sustain(on), bend(-1, 0 or 1), mod(-1 or 1),
//                          panic() })
//   k.octave, k.velocity       the Z key's octave (MIDI 12 * (octave + 1);
//                              named as the Pi's menus name notes: C3 is 60)
//   k.sustain                  the pedal held
//   k.releaseAll()             the notes, the pedal and the bend let go
//   k.label()                  "C2–G4, velocity 100"

import { Formats } from './ui/formats.js';

const Lower = { KeyZ: 0, KeyS: 1, KeyX: 2, KeyD: 3, KeyC: 4, KeyV: 5, KeyG: 6, KeyB: 7, KeyH: 8, KeyN: 9,
	KeyJ: 10, KeyM: 11, Comma: 12, KeyL: 13, Period: 14, Semicolon: 15, Slash: 16 };
const Upper = { KeyQ: 12, Digit2: 13, KeyW: 14, Digit3: 15, KeyE: 16, KeyR: 17, Digit5: 18, KeyT: 19, Digit6: 20,
	KeyY: 21, Digit7: 22, KeyU: 23, KeyI: 24, Digit9: 25, KeyO: 26, Digit0: 27, KeyP: 28, BracketLeft: 29,
	Equal: 30, BracketRight: 31 };
const Offsets = new Map(Object.entries({ ...Lower, ...Upper }));
const Top = 31;				// (the highest offset)
const Velocities = [1, 20, 40, 60, 80, 100, 127];
// the octave keys: Left and Right, and the keypad's / and *
const Octave = { ArrowLeft: -1, ArrowRight: 1, NumpadDivide: -1, NumpadMultiply: 1 };

export function pcKeyboard({ down, up, changed = () => {}, sustain = () => {}, bend = () => {}, mod = () => {}, panic = () => {} }) {
	const k = { octave: 3, velocity: 100, sustain: false };
	const held = new Map();		// code -> the note it plays
	let bent = null;		// the arrow holding the bend

	const typing = t => t instanceof Element && !!t.closest('input, textarea, select, [contenteditable=""], [contenteditable="true"]');
	const control = t => t instanceof Element && !!t.closest('[role="slider"], [role="menu"], [role="listbox"]');
	function pedal(on) {
		if (k.sustain === on) return;
		k.sustain = on;
		sustain(on);
		changed();
	}
	function releaseAll() {
		for (const note of held.values()) up(note);
		held.clear();
		pedal(false);
		if (bent) { bent = null; bend(0); }
	}
	document.addEventListener('keydown', e => {
		if (e.ctrlKey || e.altKey || e.metaKey || typing(e.target)) return;
		if (e.key === 'Escape') { panic(); return; }
		const offset = Offsets.get(e.code);
		if (offset !== undefined) {
			if (control(e.target) && /^[-+*/.\d]$/.test(e.key)) return;	// (a slider's)
			e.preventDefault();
			if (e.repeat || held.has(e.code)) return;
			const note = 12 * (k.octave + 1) + offset;
			if (note > 127) return;
			held.set(e.code, note);
			down(note, k.velocity);
			return;
		}
		if (e.code === 'Space') {
			if (control(e.target)) return;
			e.preventDefault();		// (not a focused button's click)
			pedal(true);
			return;
		}
		if (e.shiftKey && !control(e.target)) {
			const shifted = { ArrowLeft: () => { bent = e.code; bend(-1); }, ArrowRight: () => { bent = e.code; bend(1); },
				ArrowDown: () => mod(-1), ArrowUp: () => mod(1) }[e.code];
			if (shifted) {
				e.preventDefault();
				if (!e.repeat || e.code === 'ArrowDown' || e.code === 'ArrowUp') shifted();
				return;
			}
		}
		const octave = Octave[e.code] ?? Octave[e.key], velocity = { ArrowDown: -1, ArrowUp: 1 }[e.key];
		if ((!octave && !velocity) || control(e.target) || e.shiftKey) return;
		e.preventDefault();
		if (octave) k.octave = Math.max(0, Math.min(7, k.octave + octave));
		else {
			const i = Velocities.findIndex(v => v >= k.velocity);
			k.velocity = Velocities[Math.max(0, Math.min(Velocities.length - 1, i + velocity))];
		}
		changed();
	});
	document.addEventListener('keyup', e => {
		if (e.code === 'Space' && k.sustain) { e.preventDefault(); pedal(false); return; }
		if (e.code === bent) { bent = null; bend(0); return; }
		const note = held.get(e.code);
		if (note === undefined) return;
		held.delete(e.code);
		up(note);
	});
	window.addEventListener('blur', releaseAll);
	k.releaseAll = releaseAll;
	k.label = () => {
		const low = 12 * (k.octave + 1);
		return `${Formats.note(low)}–${Formats.note(Math.min(127, low + Top))}, velocity ${k.velocity}${k.sustain ? ', sustain' : ''}`;
	};
	return k;
}
