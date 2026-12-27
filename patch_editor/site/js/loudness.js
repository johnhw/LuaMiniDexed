// loudness.js: how loud a TG is, measured, and the volume that makes it as loud as another. A TG is
// played by an engine of its own, which nobody hears: a few notes in its range, as it is but for its
// pan, sends and delay. The measure is ITU-R BS.1770's (LUFS): a filter for how the ear
// hears high and low, then the power over 0.4 s; the loudest 0.4 s of each note, their
// mean. So a slow pad and a pluck come out as they seem.
//
//   loudest(left, right)            the loudest 0.4 s of a sound at 48 kHz, in LUFS (-Infinity: silent)
//   const m = await createMeter({ createEngine, schema, cores, engine, file })     file: prepare.js's coreFile, if no other
//     await m.ready(tgs)            what the TGs' voices need fetched is here: before these two
//     m.tg(tg)                      a TG (as the edit has it) in LUFS
//     m.volume(tg, lufs)            the volume (0-127) that makes it that loud, or as near as it
//                                   goes: { volume, lufs }
//     await m.match(tgs, on)        the volumes that make TGs alike: as loud as their mean, or as the
//                                   softest can be: [{ volume, was, lufs }], null for a silent one, and for
//                                   one that plays a synth that is not here, which cannot be heard here.
//                                   on(done, of) hears how far it is
//   (a measure takes some 40 ms, at once; a match lets the page go on between them)

import { caller } from './enginecall.js';
import { coreFile, createPrepare } from './prepare.js';
import { createSound } from './sound.js';
import { clamp, plain } from './util.js';

const Rate = 48000, Window = 19200, Hop = 4800;		// (0.4 s, each 0.1 s)
const Notes = [36, 48, 60, 72], Velocity = 100;
const Held = 1.0, After = 0.4;				// s: each note's, and what is heard after it
const Settle = 0.3;
const Most = 127, Near = 0.25;				// (LUFS)

// BS.1770's two filters at 48 kHz: a high shelf, then a high pass
const Shelf = [1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585];
const HighPass = [1, -2, 1, -1.99004745483398, 0.99007225036621];
function filtered(x, [b0, b1, b2, a1, a2]) {
	const y = new Float64Array(x.length);
	let x1 = 0, x2 = 0, y1 = 0, y2 = 0;
	for (let i = 0; i < x.length; i++) {
		const v = b0 * x[i] + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
		x2 = x1; x1 = x[i]; y2 = y1; y1 = v;
		y[i] = v;
	}
	return y;
}

export function loudest(...channels) {
	const heard = channels.map(x => filtered(filtered(x, Shelf), HighPass));
	const n = heard[0].length;
	let most = 0;
	for (let at = 0; at === 0 || at + Window <= n; at += Hop) {
		let sum = 0;
		for (const y of heard) for (let i = at; i < Math.min(at + Window, n); i++) sum += y[i] * y[i];
		most = Math.max(most, sum / Window);
	}
	return most > 1e-10 ? -0.691 + 10 * Math.log10(most) : -Infinity;
}

export async function createMeter({ createEngine, schema, cores, engine, file = coreFile }) {
	const M = await createEngine();
	if (!M._ed_init(Rate, 1, 16, 0)) throw new Error('the measuring engine did not start');
	const prepare = createPrepare(caller(M));
	const sound = createSound({ schema, cores, engine, call: prepare.call, tgs: 1 });
	const frames = M._ed_chunk_frames();
	const known = new Map();			// (a TG's text -> its loudness: a match asks again)

	function run(seconds, left, right, from) {
		const chunks = Math.ceil(seconds * Rate / frames);
		for (let c = 0; c < chunks; c++) {
			const p = M._ed_render() >> 2;
			if (!left) continue;
			for (let i = 0; i < frames; i++) {
				left[from + c * frames + i] = M.HEAPF32[p + 2 * i];
				right[from + c * frames + i] = M.HEAPF32[p + 2 * i + 1];
			}
		}
		return chunks * frames;
	}
	function tg(edit) {
		const alone = { ...plain(edit), channel: 1, pan: 64, reverb_send: 0, delay_send: 0, delay_ms: 0 };
		const text = JSON.stringify(alone);
		if (known.has(text)) return known.get(text);
		sound.sync({ tg: [alone], effects: {} });
		prepare.finish();		// (what its voice names is made now)
		const low = Number(alone.note_low ?? 0), high = Number(alone.note_high ?? 127);
		let notes = Notes.filter(n => n >= low && n <= high);
		if (!notes.length) notes = [Math.round((low + high) / 2)];
		const velocity = clamp(Velocity, Number(alone.velocity_low ?? 1), Number(alone.velocity_high ?? 127));
		// (a TG's volume goes to a new one a step at each zero crossing of its sound: there, on
		// a high note, before what is measured)
		sound.noteOn({ tg: 0 }, Math.max(low, Math.min(high, 96)), velocity);
		run(Settle);
		let power = 0;
		for (const note of notes) {
			sound.panic();
			run(0.02);				// (the last one's end; a voice taken up)
			const size = 2 * frames + Math.ceil((Held + After) * Rate);
			const left = new Float32Array(size), right = new Float32Array(size);
			sound.noteOn({ tg: 0 }, note, velocity);
			const n = run(Held, left, right, 0);
			sound.noteOff({ tg: 0 }, note);
			run(After, left, right, n);
			power += 10 ** (loudest(left, right) / 10) / notes.length;
		}
		const lufs = power > 0 ? 10 * Math.log10(power) : -Infinity;
		if (known.size > 200) known.clear();
		known.set(text, lufs);
		return lufs;
	}
	const here = new Set();
	async function ready(tgs) {
		for (const { file: name } of tgs.flatMap(t => cores.of(t)?.wants?.(t.voice_data) ?? [])) {
			if (!name || here.has(name)) continue;
			prepare.file(name, await file(name));
			here.add(name);
		}
	}
	const volumeOf = edit => Number(edit.volume ?? schema.sections.tg.get('volume').default);

	// (the TG's compressor comes after its volume, so a dB of one is not a dB of the other: tried
	// again a few times)
	function volume(edit, lufs) {
		let best = null, at = Math.max(1, volumeOf(edit));
		for (let tries = 0; tries < 6; tries++) {
			const is = tg({ ...edit, volume: at });
			if (!best || Math.abs(is - lufs) < Math.abs(best.lufs - lufs)) best = { volume: at, lufs: is };
			if (!Number.isFinite(is) || Math.abs(is - lufs) < Near) break;
			const next = clamp(Math.round(at * 10 ** ((lufs - is) / 20)), 1, Most);
			if (next === at) break;
			at = next;
		}
		return best;
	}
	async function match(tgs, on = () => {}) {
		await ready(tgs);
		let done = 0;
		const each = async fn => {
			const out = [];
			for (const [i, t] of tgs.entries()) {
				out.push(fn(t, i));
				on(++done, 3 * tgs.length);
				await new Promise(r => setTimeout(r));
			}
			return out;
		};
		const now = await each(t => (volumeOf(t) > 0 && !cores.foreign(t) ? tg(t) : -Infinity));
		const heard = now.filter(Number.isFinite);
		if (!heard.length) return tgs.map(() => null);
		// as loud as they are together; no louder than the softest goes
		const mean = 10 * Math.log10(heard.reduce((a, l) => a + 10 ** (l / 10), 0) / heard.length);
		const most = await each((t, i) => (Number.isFinite(now[i]) ? tg({ ...t, volume: Most }) : Infinity));
		const to = Math.min(mean, ...most);
		return each((t, i) => (Number.isFinite(now[i]) ? { was: volumeOf(t), ...volume(t, to) } : null));
	}
	return { ready, tg, volume, match };
}
