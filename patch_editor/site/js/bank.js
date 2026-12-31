// bank.js: a DX7 bank being made: 32 places, each with a voice or none. An empty place is INIT VOICE in the file.
// It is beside the edit, with steps to undo of its own; the browser keeps it with the edit (saving.js). A voice in it is
// a copy: neither the TG nor the library that it came from hears of a change here.
//
//   const b = createBank(saved, DX7)     saved: toJSON's, checked (saving.js); DX7: the core (core/core.js)
//   b.state            a state (state.js): name, and places.0 to places.31, each null or { voice, also }:
//                      the voice's table, and what a DX7 file loses of how it sounded where it came from (texts:
//                      dexed.js's tgLost), said when the bank is saved
//   b.at(i), b.count   place i (from 0); how many have a voice
//   b.put(i, place)    b.fill(i, places): so many, from place i on; how many there was room for
//   b.clear(i)    b.empty()    all of them
//   b.swap(i, j)       two places change places
//   b.rename(i, name)  the voice there has another name here
//   b.open(voices, name)   voices (tables) in place of all there is; those past the 32nd are left out, and an
//                      INIT VOICE is an empty place
//   b.entries()        the 32 for a file, as files.js's saveDX7 takes them
//   b.toJSON()

import { createState } from './state.js';
import { equal, plain } from './util.js';

export const Places = 32;

export function createBank(saved, DX7) {
	const state = createState(plain(saved ?? { name: 'My bank', places: Array(Places).fill(null) }));
	const init = DX7.initVoice();
	const at = i => state.root.places[i];
	const set = (i, place) => state.set(`places.${i}`, place);
	const step = (label, fn) => { state.begin(label); fn(); state.end(); };
	const b = {
		state, at,
		get count() { return state.root.places.filter(Boolean).length; },
		put: (i, { voice, also = [] }) => set(i, plain({ voice, also })),
		fill(i, list) {
			const some = list.slice(0, Places - i);
			step('fill', () => some.forEach((p, k) => b.put(i + k, p)));
			return some.length;
		},
		clear: i => set(i, null),
		empty: () => step('empty', () => { for (let i = 0; i < Places; i++) set(i, null); }),
		swap: (i, j) => step('move', () => { const a = at(i); set(i, at(j)); set(j, a); }),
		rename(i, name) { if (at(i) && at(i).voice.name !== name) set(i, { ...at(i), voice: { ...at(i).voice, name } }); },
		open: (voices, name) => step('open', () => {
			state.set('name', name);
			for (let i = 0; i < Places; i++) set(i, voices[i] && !equal(voices[i], init) ? plain({ voice: voices[i], also: [] }) : null);
		}),
		entries: () => state.root.places.map((p, i) => (p ? { ...p, what: `Place ${i + 1} (${p.voice.name})` } : { voice: init, what: `Place ${i + 1}` })),
		toJSON: () => state.root,
	};
	return b;
}
