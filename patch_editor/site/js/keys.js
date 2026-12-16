// keys.js: the PC keyboard as a piano. The A row is the white keys and the
// row above it the black ones (by the keys' places, whatever the layout):
//
//    W E   T Y U   O P          C# D#   F# G# A#   C# D#
//   A S D F G H J K L ; '      C  D  E  F  G  A  B  C  D  E  F
//
// Z and X: an octave down and up; C and V: the velocity down and up. Keys
// typed into a text box, or with Ctrl, Alt or Meta, are not notes.
//
//   const k = pcKeyboard({ down(note, velocity), up(note), changed() })
//   k.octave, k.velocity       (C4, middle C, is MIDI note 60)
//   k.releaseAll()
//   k.label()                  "C4–F5, velocity 100"

const White = ['KeyA', 'KeyS', 'KeyD', 'KeyF', 'KeyG', 'KeyH', 'KeyJ', 'KeyK', 'KeyL', 'Semicolon', 'Quote'];
const WhiteSteps = [0, 2, 4, 5, 7, 9, 11, 12, 14, 16, 17];
const Black = { KeyW: 1, KeyE: 3, KeyT: 6, KeyY: 8, KeyU: 10, KeyO: 13, KeyP: 15 };
const Offsets = new Map([...White.map((k, i) => [k, WhiteSteps[i]]), ...Object.entries(Black)]);
const Velocities = [1, 20, 40, 60, 80, 100, 127];
const Names = ['C', 'C#', 'D', 'D#', 'E', 'F', 'F#', 'G', 'G#', 'A', 'A#', 'B'];
export const noteName = n => `${Names[n % 12]}${Math.floor(n / 12) - 1}`;

export function pcKeyboard({ down, up, changed = () => {} }) {
	const k = { octave: 4, velocity: 100 };
	const held = new Map();		// code -> the note it plays

	const typing = e => {
		const t = e.target;
		return t instanceof HTMLElement && (t.isContentEditable || /^(INPUT|TEXTAREA|SELECT)$/.test(t.tagName));
	};
	function releaseAll() {
		for (const note of held.values()) up(note);
		held.clear();
	}
	document.addEventListener('keydown', e => {
		if (e.ctrlKey || e.altKey || e.metaKey || typing(e)) return;
		const offset = Offsets.get(e.code);
		if (offset !== undefined) {
			e.preventDefault();
			if (e.repeat || held.has(e.code)) return;
			const note = 12 * (k.octave + 1) + offset;
			if (note > 127) return;
			held.set(e.code, note);
			down(note, k.velocity);
			return;
		}
		const step = { KeyZ: ['octave', -1], KeyX: ['octave', 1], KeyC: ['velocity', -1], KeyV: ['velocity', 1] }[e.code];
		if (!step) return;
		e.preventDefault();
		if (step[0] === 'octave') k.octave = Math.max(0, Math.min(8, k.octave + step[1]));
		else {
			const i = Velocities.findIndex(v => v >= k.velocity);
			k.velocity = Velocities[Math.max(0, Math.min(Velocities.length - 1, i + step[1]))];
		}
		changed();
	});
	document.addEventListener('keyup', e => {
		const note = held.get(e.code);
		if (note === undefined) return;
		held.delete(e.code);
		up(note);
	});
	window.addEventListener('blur', releaseAll);
	k.releaseAll = releaseAll;
	k.label = () => `${noteName(12 * (k.octave + 1))}–${noteName(12 * (k.octave + 1) + 17)}, velocity ${k.velocity}`;
	return k;
}
