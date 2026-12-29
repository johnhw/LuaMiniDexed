// The library: what the editor keeps besides the edit, so that nothing
// picked over is lost. When a pick would replace a voice (a bank's voice,
// an imported TG) or the whole performance (another performance, an
// imported one), what it replaces is kept first, in a list, and listed to
// pick from as the banks' voices are. One that is equal to a thing listed
// is not kept again.
//
// A kept thing is labelled by its name; by "NAME (edited)" if a thing
// listed has that name ("NAME (edited 2)" and on after that), so the list
// has each label once.
//
//   setTree(state, path, value)  every value under path ('': the whole
//                              edit) to value's, a leaf at a time (so what
//                              shows each hears of it); what value has not
//                              is set to undefined (its default). A list
//                              of another length, or a table in place of
//                              a value or the other way (a response), is
//                              set as one; so is a table with a dot in a
//                              name (a script's data: no path leads there)
//   changeSynth(state, t, from, to, voice)   TG t of the edit goes from one synth to
//                              another (core.js's; from null: one that is not
//                              here), as one step. Its voice stays in the edit
//                              (sounds.NAME), and is back with that synth, as on
//                              the Pi; one it has not played has voice. The
//                              DX7 (first: true) is said by naming no synth
//   unison(tg, count, cents, random)   count copies of a TG's settings,
//                              detuned across -cents..cents (whole
//                              cents) by systematic sampling: evenly
//                              spaced from a random start, so no two the
//                              same (while count <= 2 * cents), in a
//                              random order (random() 0..1, as
//                              Math.random)
//   pasteInto(copied, into)    a copied TG as pasted over the TG into: the
//                              copy's settings and voice (into's voice if
//                              it has none, and both play one synth), with
//                              into's MIDI channel
//   labelFor(name, taken)      the label of a thing of that name, taken a
//                              Set of the labels in use
//   createList(entries, { names })   entries [{ label, value }]; names()
//                              the labels of things listed elsewhere (the
//                              banks' voices)
//     list.entries             [{ label, value }]
//     list.find(value)         the index of the entry equal to value (the
//                              same leaves: util.js), or -1
//     list.label(value, name)  what value would be listed as, kept now
//     list.keep(value, name, others)   keeps value (a copy) unless one
//                              listed, or one of others, is equal: the
//                              entry kept, or null
//     list.add(value, name)    keeps value: the entry, or the equal one
//     list.remove(i)
//     list.watch(fn)           fn() after each change of the list
//     list.toJSON()            the entries, to store
//   createBanks(fixed, loaded)  the banks to pick voices from: fixed (the
//                              ROM's) and those loaded ({ name, voices })
//     banks.list               all of them, the fixed first
//     banks.voices()           every bank's voices
//     banks.add(name, voices)  the index of the bank loaded (labelled as
//                              a kept thing is), or of the equal one
//     banks.removable(i)       banks.remove(i)    (a loaded one)
//     banks.watch(fn)          banks.toJSON()     (the loaded ones)

import { equal, given, isTable, leafCache, leaves, plain, sameLeaves } from './util.js';

const kind = v => (Array.isArray(v) ? `list of ${v.length}` : isTable(v) ? 'table' : given(v) ? 'value' : 'none');

export function setTree(state, path, value) {
	const now = path ? state.get(path) : state.root;
	const a = kind(now), b = kind(value);
	const dotted = [now, value].some(t => isTable(t) && Object.keys(t).some(k => k.includes('.')));
	const within = dotted ? false : a === b ? isTable(value) : (a === 'table' && b === 'none') || (a === 'none' && b === 'table');
	if (!within) return state.set(path, structuredClone(value));
	if (b === 'table' && a === 'none') state.set(path, {});
	for (const k of new Set([...Object.keys(now ?? {}), ...Object.keys(value ?? {})]))
		setTree(state, path ? `${path}.${k}` : k, value?.[k]);
	if (b === 'none') state.set(path, undefined);
}

// The compressor that a synth's TG has when nobody has said (tone.lua): on for the DX7, off for the others
const Compressor = 'compressor.enabled';
const compressorOf = core => (!core || core.first ? true : core.tone.get(Compressor)?.default);

export function changeSynth(state, t, from, to, voice) {
	const root = `tg.${t}`, had = state.get(`${root}.sounds.${to.Name}`);
	state.begin(`synth: TG ${t + 1}, ${to.Label}`);
	if (from) state.set(`${root}.sounds.${from.Name}`, plain(state.get(`${root}.voice_data`)));
	state.set(`${root}.synth`, to.first ? undefined : to.Name);
	// (its switch, if nobody has turned it, is the new synth's; one with no compressor leaves it)
	const on = state.get(`${root}.${Compressor}`), next = compressorOf(to);
	if (given(on) && given(next) && on === (compressorOf(from) ?? true)) state.set(`${root}.${Compressor}`, next);
	setTree(state, `${root}.voice_data`, plain(had ?? voice));
	state.end();
}

export function unison(tg, count, cents = 7, random = Math.random) {
	// systematic sampling: count even steps across the range, from a
	// random start within the first, then dealt out in a random order
	const step = 2 * cents / count, start = random();
	const detunes = Array.from({ length: count }, (_, i) =>
		Math.max(-cents, Math.min(cents, Math.round(-cents + (i + start) * step))) + 0);	// (+ 0: no -0)
	for (let i = count - 1; i > 0; i--) {
		const j = Math.floor(random() * (i + 1));
		[detunes[i], detunes[j]] = [detunes[j], detunes[i]];
	}
	return detunes.map(detune => ({ ...structuredClone(tg), detune }));
}

export function pasteInto(copied, into) {
	const tg = structuredClone(copied);
	if (!tg.voice_data && into.voice_data && tg.synth === into.synth) tg.voice_data = structuredClone(into.voice_data);
	if (into.channel === undefined) delete tg.channel;
	else tg.channel = into.channel;
	return tg;
}

export function labelFor(name, taken) {
	name = String(name ?? '').trimEnd() || 'Untitled';
	if (!taken.has(name)) return name;
	for (let n = 1; ; n++) {
		const label = n === 1 ? `${name} (edited)` : `${name} (edited ${n})`;
		if (!taken.has(label)) return label;
	}
}

export function createList(entries = [], { names = () => [] } = {}) {
	const watchers = new Set();
	const leavesOf = leafCache();		// (an entry's value is not changed)
	const changed = () => { for (const fn of watchers) fn(); };
	const taken = () => new Set([...names(), ...list.entries.map(e => e.label)]);

	const list = {
		entries: entries.map(({ label, value }) => ({ label, value })),
		find(value) {
			const l = leaves(value);
			return list.entries.findIndex(e => sameLeaves(leavesOf(e.value), l));
		},
		label: (value, name) => labelFor(name, taken()),
		keep(value, name, others = []) {
			if (list.find(value) >= 0 || others.some(o => equal(o, value))) return null;
			const e = { label: labelFor(name, taken()), value: plain(value) };
			list.entries.push(e);
			changed();
			return e;
		},
		add(value, name) {
			const i = list.find(value);
			return i >= 0 ? list.entries[i] : list.keep(value, name);
		},
		remove(i) {
			list.entries.splice(i, 1);
			changed();
		},
		watch(fn) {
			watchers.add(fn);
			return () => watchers.delete(fn);
		},
		toJSON: () => list.entries.map(({ label, value }) => ({ label, value })),
	};
	return list;
}

export function createBanks(fixed, loaded = []) {
	const watchers = new Set();
	const banks = {
		list: [...fixed, ...loaded],
		voices: () => banks.list.flatMap(b => b.voices),
		add(name, voices) {
			const i = banks.list.findIndex(b => b.voices.length === voices.length && b.voices.every((v, k) => equal(v, voices[k])));
			if (i >= 0) return i;
			banks.list.push({ name: labelFor(name, new Set(banks.list.map(b => b.name))), voices });
			for (const fn of watchers) fn();
			return banks.list.length - 1;
		},
		removable: i => i >= fixed.length && i < banks.list.length,
		remove(i) {
			if (!banks.removable(i)) return;
			banks.list.splice(i, 1);
			for (const fn of watchers) fn();
		},
		watch(fn) {
			watchers.add(fn);
			return () => watchers.delete(fn);
		},
		toJSON: () => banks.list.slice(fixed.length),
	};
	return banks;
}
