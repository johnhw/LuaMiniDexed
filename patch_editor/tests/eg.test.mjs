// The envelope's model (site/js/ui/egmodel.js) against the engine: the
// times the graph shows are the times a note takes.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { engine, peaks } from './engine-api.mjs';
import { segments, Amp, Pitch, level, rateFor } from '../site/js/ui/egmodel.js';

const rate = 48000;

// an engine with nothing but the TG's voice: no compressor (it would hold
// the level up), no effects (a reverb's tail would fill the quiet)
async function bare() {
	const E = await engine(rate);
	E.M._ed_tg_param(0, E.tgParams().compressor.id, 0);
	E.M._ed_tg_param(0, E.tgParams().reverb_send.id, 0);
	for (const e of E.effects()) {
		const p = e.params.findIndex(p => p.name === 'enabled');
		if (p >= 0) E.M._ed_fx_set(e.id, p, 0);
	}
	return E;
}

// OP1 alone (algorithm 32), its EG rates r and levels l
function voice(r, l) {
	const v = new Uint8Array(156);
	for (let op = 0; op < 6; op++) { v[op * 21 + 18] = 1; v[op * 21 + 20] = 7; }
	const o = 5 * 21;				// OP1's bytes come last
	v.set([...r, ...l], o);
	v[o + 16] = 99;
	v.set([99, 99, 99, 99, 50, 50, 50, 50], 126);
	v[134] = 31; v[144] = 24; v[155] = 63;
	return v;
}
// each chunk's peak, from the key going down, and a chunk's seconds
// (each note on its own engine: one struck after others can start where
// an earlier one's voice left off)
async function play(r, l, chunks) {
	const E = await bare();
	E.loadVoice(0, voice(r, l));
	E.M._ed_keydown(0, 69, 127);
	return [Array.from({ length: chunks }, () => peaks(E, 1).l), E.chunk / rate];
}
const Db = 256 / 6.0206;		// the engine's level steps in a dB
const Span = 3840 - 16;			// level 99 to 0, in those steps

test('a decay takes the time the model gives', async () => {
	for (const r2 of [30, 45, 60]) {
		const [env, dt] = await play([99, r2, 99, 99], [99, 0, 0, 0], 2500);
		const top = Math.max(...env.slice(0, 20));
		const at = db => env.findIndex((p, i) => i > 5 && p < top * 10 ** (-db / 20)) * dt;
		const model = segments(Amp, [99, r2, 99, 99], [99, 0, 0, 0])[1].seconds;
		// from 10 dB down to 40 dB down (the note's first moments aside)
		const got = at(40) - at(10);
		const want = model * 30 * Db / Span;
		assert.ok(Math.abs(got - want) < 0.05 * want + 2 * dt,
			`rate ${r2}, 10 to 40 dB down: engine ${got.toFixed(3)} s, model ${want.toFixed(3)} s`);
	}
});

test('an attack takes the time the model gives', async () => {
	for (const r1 of [20, 35]) {
		const [env, dt] = await play([r1, 99, 99, 99], [99, 99, 99, 0], 2500);
		const top = Math.max(...env);
		const got = env.findIndex(p => p > top * 10 ** (-1 / 20)) * dt;
		const seg = segments(Amp, [r1, 99, 99, 99], [99, 99, 99, 0])[0];
		// when the model's curve is 1 dB under the top
		const near = seg.points.find(([, y]) => y >= 1 - Db / Span)[0];
		assert.ok(Math.abs(got - near) < 0.1 * near + 2 * dt,
			`rate ${r1}: engine ${got.toFixed(3)} s, model ${near.toFixed(3)} s`);
	}
});

test('a level and a rate come back from where they are drawn', () => {
	for (let l = 0; l < 100; l += 7) {
		assert.equal(level(Pitch, Pitch.levelY(l)), l);
		// (an operator's levels come in pairs the engine plays alike: 20 and 21)
		assert.equal(Amp.levelY(level(Amp, Amp.levelY(l))), Amp.levelY(l));
	}
	for (let r = 0; r < 100; r += 11) {
		const s = segments(Amp, [99, r, 99, 99], [99, 20, 0, 0])[1].seconds;
		const back = rateFor(Amp, 1, 1, 20, s);
		assert.equal(segments(Amp, [99, back, 99, 99], [99, 20, 0, 0])[1].seconds, s);
	}
});
