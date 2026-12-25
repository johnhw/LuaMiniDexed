// waves.js: the table waves' harmonics, as waves.lua has them (its
// formulas: the vectors check them, patch_editor/tests), and the engine's
// table slots, given out as waves.lua's M.table_slot gives them.
//
//   Harmonics[name](p1, p2)   the amplitudes of harmonics 1, 2, ... (at
//                             most MaxHarmonics); undefined: not a table wave
//   Morphs[name]              a morph wave's 2 to 8 tables, the sine first, each
//                             (p2) => ({ amps, phases }) (phases may be left
//                             out: 0); its amount goes through them
//   const t = tableSlots(count, build)
//     t.assign(tg, op, wave, p1, p2)   the list of slots operator (tg, op)
//                                      plays for a table wave, one, or a
//                                      morph's (each built with build(slot,
//                                      amps, mine, phases) if no slot has it; mine:
//                                      one (tg, op) plays, to be stopped
//                                      first); fewer if there are no more
//                                      slots ([]: a sine)
//     t.release(tg, op)                it plays none

export const MaxHarmonics = 16;
export const MostTables = 8;	// a morph's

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

// The morph waves (p2: the harmonics kept, but of those in Fixed). Styled after
// the CZ-101's, two tables: from the sine to a shape as the amount rises
const sine = () => ({ amps: [1] });
const shape = f => p2 => ({ amps: Array.from({ length: Math.max(1, Math.min(p2, MaxHarmonics)) }, (_, i) => f(i + 1)) });
export const Morphs = {
	czsaw: [sine, shape(k => 1 / k)],
	czsquare: [sine, shape(k => (k % 2 === 1 ? 1 / k : 0))],
	czpulse: [sine, shape(k => Math.sin(Math.PI * k / 4) / k)],	// (a quarter's duty)
	czdouble: [sine, () => ({ amps: [0.5, 1] })],
};
const Fixed = new Set(['czdouble', 'wtscan']);	// (no p2)

// The harmonics of a cycle y(t), t from 0 to 1 (waves.cycle)
const Points = 512, Silent = 1e-6;
const sines = Array.from({ length: Points }, (_, i) => Math.sin(2 * Math.PI * i / Points));
function cycle(y) {
	const ys = sines.map((_, i) => y(i / Points)), amps = [], phases = [];
	for (let k = 1; k <= MaxHarmonics; k++) {
		let a = 0, b = 0;
		for (let i = 0, at = 0; i < Points; i++, at = (at + k) % Points) {
			a += ys[i] * sines[at];
			b += ys[i] * sines[(at + Points / 4) % Points];
		}
		amps.push(2 / Points * Math.sqrt(a * a + b * b));
		phases.push(Math.atan2(b, a));
	}
	const most = Math.max(...amps);
	amps.forEach((a, i) => { if (a < Silent * most) amps[i] = phases[i] = 0; });
	return { amps, phases };
}
const ofCycle = y => {
	let made;
	return count => {
		made ??= cycle(y);
		return count >= 1 && count < MaxHarmonics ? { amps: made.amps.slice(0, count), phases: made.phases.slice(0, count) } : made;
	};
};
// 7 settings after the sine's, from from to to in like ratios
const ratios = (from, to) => Array.from({ length: 7 }, (_, i) => from * (to / from) ** ((i + 1) / 7));
// Phase distortion: the cosine at the bent phase; waveshaping: the sine
// through a curve (waves.pd, waves.shape)
const pd = (bend, from, to) => [sine, ...ratios(from, to).map(d => ofCycle(t => -Math.cos(2 * Math.PI * bend((t + 0.25) % 1, d))))];
const ws = (curve, from, to) => [sine, ...ratios(from, to).map(a => ofCycle(t => curve(Math.sin(2 * Math.PI * t), a)))];
const half = (p, d) => (p < d ? p / (2 * d) : 0.5);
Object.assign(Morphs, {
	pdsaw: pd((p, d) => (p < d ? p / (2 * d) : 0.5 + (p - d) / (2 * (1 - d))), 0.5, 0.05),
	pdsquare: pd((p, d) => (p < 0.5 ? half(p, d) : 0.5 + half(p - 0.5, d)), 0.5, 0.05),
	pdpulse: pd((p, d) => (p < d ? p / d : 1), 1, 0.1),
	// (a second cycle after the first, growing in height as well as in width)
	pddouble: pd((p, d) => (p < d ? p / d
		: 1 + Math.acos(1 - (2 * (1 - d)) ** 2 * (1 - Math.cos(2 * Math.PI * (p - d) / (1 - d)))) / (2 * Math.PI)), 1, 0.5),
	pdsawpulse: pd((p, d) => (p < 0.5 ? p : 0.5 + half(p - 0.5, d)), 0.5, 0.05),
	wsodd: ws((x, a) => (1 - Math.exp(-2 * a * x)) / (1 + Math.exp(-2 * a * x)), 0.5, 12),	// (tanh a x)
	wseven: ws((x, a) => x + Math.sqrt(a / 12) * (Math.exp(a * (x - 1)) + Math.exp(-a * (x + 1)) - 2 * Math.exp(-a))
		/ (1 + Math.exp(-2 * a) - 2 * Math.exp(-a)), 0.5, 12),
	wstilt: ws((x, a) => Math.exp(a * (x - 1)), 0.25, 20),
	// the fundamental and one harmonic, from the 2nd to the 8th
	wtscan: [sine, ...[2, 3, 4, 5, 6, 7, 8].map(k => () =>
		({ amps: Array.from({ length: k }, (_, i) => (i === 0 ? 1 : i === k - 1 ? 0.8 : 0)) }))],
});

// The slots: one per wave and parameters (a morph's: one a table, its p2's; the
// sine one for all), shared by the operators that play them; a new one takes
// a slot never used, else the one unused longest that no operator plays (the
// engine will not rewrite a played one)
export function tableSlots(count, build) {
	const keys = new Map();		// slot -> key
	const stamps = new Map();	// slot -> when last wanted
	const plays = new Map();	// "tg.op" -> its slots
	let clock = 0;

	// the slot with key's table for who (made with make() if none has it; none
	// of list), or -1
	function take(who, key, make, list) {
		clock++;
		for (const [slot, k] of keys) {
			if (k === key) { stamps.set(slot, clock); return slot; }
		}
		const busy = new Set(list);
		for (const [w, slots] of plays) if (w !== who) slots.forEach(s => busy.add(s));
		const free = [];
		for (let s = 0; s < count; s++) if (!busy.has(s)) free.push(s);
		free.sort((a, b) => (stamps.get(a) ?? -1) - (stamps.get(b) ?? -1));
		if (!free.length) return -1;	// (every slot played)
		const slot = free[0];
		// (its own, to be rewritten: build hears so, to stop the
		// operator playing it first)
		const mine = plays.get(who)?.includes(slot) ?? false;
		if (mine) plays.delete(who);
		const { amps, phases } = make();
		build(slot, amps, mine, phases);
		keys.set(slot, key);
		stamps.set(slot, clock);
		return slot;
	}

	function release(tg, op) { plays.delete(`${tg}.${op}`); }

	function assign(tg, op, wave, p1, p2) {
		const who = `${tg}.${op}`, harmonics = Harmonics[wave], morph = Morphs[wave], list = [];
		const q = Fixed.has(wave) ? 0 : p2;	// (a parameter it does not have: 0, as waves.lua)
		const tables = harmonics ? [[`${wave}:${p1}:${p2}`, () => ({ amps: harmonics(p1, p2) })]]
			: (morph ?? []).map((t, i) => [t === sine ? 'sine' : `${wave}:t${i}:${q}`, () => t(q)]);
		for (const [key, make] of tables) {
			const slot = take(who, key, make, list);
			if (slot < 0) break;	// (a morph goes through those there are)
			list.push(slot);
		}
		if (list.length) plays.set(who, list);
		else plays.delete(who);
		return list;
	}
	return { assign, release };
}
