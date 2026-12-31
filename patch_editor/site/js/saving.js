// saving.js: the edit, kept by the browser (local storage) a moment after each change, so that a reload loses
// nothing. One page at a time keeps it: once another has written there, this one stops, and says so, as it
// would write over what the other kept.
//
//   const k = keeper({ key, version, contents, open, show, tell })
//     contents()     what to keep, an object
//     open()         true while a step is open (a drag, the library looked through): kept once it has ended
//     show(why)      the page's sign that changes are not kept, and why; show(null): they are
//     tell(text)     said to the user, once
//   k.read()         what was kept last, or null (none, or not to be read: put aside, under key + "-damaged")
//   k.aside()        puts what was read aside, as damaged, before it is written over
//   k.later()        keeps it, a moment from now
//   k.flush()        keeps it now, if that is still to be done (the page goes)
//   k.taken()        another page has written there
//   k.stop()         nothing more is kept (Reset)
//   checked(saved, tgs, { readTG, voice })   what of k.read()'s the editor can use: { edit (or undefined), kept, perfs,
//                    banks, making (bank.js's, or undefined), synths, damaged: true if something was left out }. readTG(tg): for a TG of an older form;
//                    voice(v, tg): whether v can be a voice of the synth that tg plays (none: the DX7's).
//                    synths: { [name] = the kept voices of that synth }

import { Places } from './bank.js';
import { isObject } from './util.js';

const Taken = 'The editor is open in another page, which has changed the edit since: changes here are not kept. Reload this page to take up the other\'s edit, or export what you have here first.';

export function keeper({ key, version, contents, open = () => false, show = () => {}, tell = () => {},
	storage = () => localStorage, delay = 300 }) {
	let last = null, timer = null, taken = false, stopped = false, told = null;
	const there = () => { try { return storage().getItem(key); } catch { return null; } };	// (the browser may block it)
	const once = (what, text) => { if (told !== what) { told = what; tell(text); } };
	const k = {
		read() {
			last = there();
			if (last === null) return null;
			try {
				const s = JSON.parse(last);
				if (s?.version === version) return s;
			} catch { /* cut short */ }
			k.aside();
			tell(`What the browser kept of the last visit cannot be read by this page: it is put aside in the browser's local storage, as ${key}-damaged, until Reset.`);
			return null;
		},
		aside() {
			try { storage().setItem(`${key}-damaged`, last); } catch { /* no room */ }
		},
		later() {
			clearTimeout(timer);
			timer = stopped ? null : setTimeout(keep, delay);
		},
		flush() { if (timer !== null) keep(); },
		taken() { taken = true; show(Taken); },
		stop() { stopped = true; clearTimeout(timer); timer = null; },
	};
	function keep() {
		if (open()) return k.later();
		clearTimeout(timer);
		timer = null;
		if (!taken && there() !== last) k.taken();	// (not every page is told: one the browser had put by)
		if (taken) return once('taken', Taken);
		try {
			const text = JSON.stringify({ version, ...contents() });
			storage().setItem(key, text);
			last = text;
		} catch (e) {
			show(`The browser did not keep the edit (${e.name}: its storage is likely full), so a reload would lose the changes since. Remove a loaded bank, or forget kept voices and performances, then change something; or export the performance.`);
			return once('full', `The browser did not keep the edit: ${e.message}\n\nA reload would lose the changes from now on. Remove a loaded bank, or forget kept voices and performances; or export the performance.`);
		}
		told = null;
		show(null);
	}
	return k;
}

export function checked(saved, tgs, { readTG = tg => tg, voice: valid = v => isObject(v) && typeof v.name === 'string' && Array.isArray(v.ops) } = {}) {
	const voice = (v, tg) => valid(v, tg);
	const perf = p => isObject(p) && Array.isArray(p.tg) && p.tg.length === tgs && p.tg.every(tg => isObject(tg) && voice(tg.voice_data, tg));
	const listed = value => e => isObject(e) && typeof e.label === 'string' && value(e.value);
	const bank = b => isObject(b) && typeof b.name === 'string' && Array.isArray(b.voices) && b.voices.every(v => voice(v));
	const out = { edit: undefined, kept: [], perfs: undefined, banks: [], synths: {}, damaged: false };
	if (!saved) return out;
	if (perf(saved.edit)) out.edit = { ...saved.edit, tg: saved.edit.tg.map(readTG) };
	else out.damaged = true;
	for (const [name, ok] of [['kept', listed(v => voice(v))], ['perfs', listed(perf)], ['banks', bank]]) {
		if (saved[name] === undefined) continue;		// (an older page's)
		const list = Array.isArray(saved[name]) ? saved[name] : [null];
		out[name] = list.filter(ok);
		if (out[name].length < list.length) out.damaged = true;
	}
	if (saved.making !== undefined) {
		const { name, places } = isObject(saved.making) ? saved.making : {};
		const place = p => isObject(p) && voice(p.voice) && Array.isArray(p.also) && p.also.every(t => typeof t === 'string');
		if (typeof name === 'string' && Array.isArray(places) && places.length === Places) {
			out.making = { name, places: places.map(p => (place(p) ? p : null)) };
			if (places.some(p => p !== null && !place(p))) out.damaged = true;
		} else out.damaged = true;
	}
	out.perfs = out.perfs?.map(p => ({ ...p, value: { ...p.value, tg: p.value.tg.map(readTG) } }));
	for (const [synth, list] of Object.entries(isObject(saved.synths) ? saved.synths : {})) {
		out.synths[synth] = (Array.isArray(list) ? list : [null]).filter(listed(v => voice(v, { synth })));
		if (out.synths[synth].length < (list?.length ?? 1)) out.damaged = true;
	}
	return out;
}
