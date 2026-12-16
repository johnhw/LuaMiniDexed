// waves.js: the table waves' harmonics, as waves.lua has them (its four
// formulas: the vectors check them, patch_editor/tests), and the engine's
// table slots, given out as waves.lua's M.table_slot gives them.
//
//   Harmonics[name](p1, p2)   the amplitudes of harmonics 1, 2, ... (at
//                             most MaxHarmonics); undefined: not a table wave
//   const t = tableSlots(count, build)
//     t.assign(tg, op, wave, p1, p2)   the slot operator (tg, op) plays for
//                                      a table wave (built with build(slot,
//                                      amps) if no slot has it), or -1
//     t.release(tg, op)                it plays none

export const MaxHarmonics = 16;

// harmonics first, first + step, ... with r^((k - k0) / step); harmonic 1 always
const series = (first, step, k0) => (p1, p2) => {
	const r = p1 / 99, n = Math.max(1, Math.min(p2, MaxHarmonics));
	const amps = new Array(n).fill(0);
	amps[0] = 1;
	for (let k = first; k <= n; k += step) amps[k - 1] = r ** ((k - k0) / step);
	return amps;
};

export const Harmonics = {
	all: series(1, 1, 1),
	odds: series(1, 2, 1),
	evens: series(2, 2, 0),
	res: (p1, p2) => {	// a bell around the centre p1, p2 tenths of a harmonic wide
		const c = Math.max(1, p1), w = Math.max(1, p2) / 10;
		return Array.from({ length: MaxHarmonics }, (_, i) => Math.exp(-(((i + 1 - c) / w) ** 2)));
	},
};

// The slots: one per wave and parameters, shared by the operators that
// play it; a new one takes a slot never used, else the one unused longest
// that no operator plays (the engine will not rewrite a played one)
export function tableSlots(count, build) {
	const keys = new Map();		// slot -> key
	const stamps = new Map();	// slot -> when last wanted
	const plays = new Map();	// "tg.op" -> slot
	let clock = 0;

	function assign(tg, op, wave, p1, p2) {
		const harmonics = Harmonics[wave];
		const who = `${tg}.${op}`;
		if (!harmonics) { plays.delete(who); return -1; }
		const key = `${wave}:${p1}:${p2}`;
		clock++;
		for (const [slot, k] of keys) {
			if (k === key) { stamps.set(slot, clock); plays.set(who, slot); return slot; }
		}
		const busy = new Set([...plays].filter(([w]) => w !== who).map(([, s]) => s));
		const free = [];
		for (let s = 0; s < count; s++) if (!busy.has(s)) free.push(s);
		free.sort((a, b) => (stamps.get(a) ?? -1) - (stamps.get(b) ?? -1));
		if (!free.length) { plays.delete(who); return -1; }	// (every slot played: a sine)
		const slot = free[0];
		plays.delete(who);	// (its own, to be rewritten)
		build(slot, harmonics(p1, p2));
		keys.set(slot, key);
		stamps.set(slot, clock);
		plays.set(who, slot);
		return slot;
	}
	return { assign, release: (tg, op) => plays.delete(`${tg}.${op}`) };
}
