// waves.js: the table waves' harmonics, as waves.lua has them (its
// formulas: the vectors check them, patch_editor/tests), and the engine's
// table slots, given out as waves.lua's M.table_slot gives them.
//
//   Harmonics[name](p1, p2)   the amplitudes of harmonics 1, 2, ... (at
//                             most MaxHarmonics); undefined: not a table wave
//   Morphs[name](p2)          a morph wave's second table (its first is the
//                             sine), mixed with the first by its amount
//   const t = tableSlots(count, build)
//     t.assign(tg, op, wave, p1, p2)   [slot, slot2]: the slots operator
//                                      (tg, op) plays for a table wave
//                                      (built with build(slot, amps, mine)
//                                      if no slot has it; mine: one (tg, op)
//                                      plays, to be stopped first), and a morph wave's
//                                      second table; -1: none (a sine; a
//                                      morph's first table alone)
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

// The morph waves, styled after the CZ-101's: from the sine to a shape of
// p2 harmonics (czdouble: two, and no p2) as the amount rises
const shape = f => p2 => Array.from({ length: Math.max(1, Math.min(p2, MaxHarmonics)) }, (_, i) => f(i + 1));
export const Morphs = {
	czsaw: shape(k => 1 / k),
	czsquare: shape(k => (k % 2 === 1 ? 1 / k : 0)),
	czpulse: shape(k => Math.sin(Math.PI * k / 4) / k),	// (a quarter's duty)
	czdouble: () => [0.5, 1],
};
const Fixed = new Set(['czdouble']);	// (no p2)
const sine = () => [1];

// The slots: one per wave and parameters (a morph's two: its p2's), shared
// by the operators that play them; a new one takes a slot never used, else
// the one unused longest that no operator plays (the engine will not
// rewrite a played one)
export function tableSlots(count, build) {
	const keys = new Map();		// slot -> key
	const stamps = new Map();	// slot -> when last wanted
	const plays = new Map();	// "tg.op" (and "tg.op b", a morph's second) -> slot
	let clock = 0;

	// the slot with key's table for who (made with make() if none has it;
	// not keep), or -1
	function take(who, own, key, make, keep) {
		clock++;
		for (const [slot, k] of keys) {
			if (k === key) { stamps.set(slot, clock); plays.set(who, slot); return slot; }
		}
		const busy = new Set([...plays].filter(([w]) => !own.includes(w)).map(([, s]) => s));
		const free = [];
		for (let s = 0; s < count; s++) if (!busy.has(s) && s !== keep) free.push(s);
		free.sort((a, b) => (stamps.get(a) ?? -1) - (stamps.get(b) ?? -1));
		if (!free.length) { plays.delete(who); return -1; }	// (every slot played)
		const slot = free[0];
		// (its own, to be rewritten: build hears so, to stop the
		// operator playing it first)
		const mine = own.some(w => plays.get(w) === slot);
		for (const w of own) if (plays.get(w) === slot) plays.delete(w);
		build(slot, make(), mine);
		keys.set(slot, key);
		stamps.set(slot, clock);
		plays.set(who, slot);
		return slot;
	}

	function release(tg, op) {
		plays.delete(`${tg}.${op}`);
		plays.delete(`${tg}.${op} b`);
	}

	function assign(tg, op, wave, p1, p2) {
		const who = `${tg}.${op}`, who2 = `${who} b`, own = [who, who2];
		const harmonics = Harmonics[wave], morph = Morphs[wave];
		if (harmonics) {
			plays.delete(who2);
			return [take(who, own, `${wave}:${p1}:${p2}`, () => harmonics(p1, p2)), -1];
		}
		if (!morph) { release(tg, op); return [-1, -1]; }
		const q = Fixed.has(wave) ? 0 : p2;	// (a parameter it does not have: 0, as waves.lua)
		const a = take(who, own, `${wave}:a:${q}`, sine);
		if (a < 0) { plays.delete(who2); return [-1, -1]; }
		return [a, take(who2, own, `${wave}:b:${q}`, () => morph(q), a)];
	}
	return { assign, release };
}
