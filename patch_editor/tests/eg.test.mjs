// The envelope as drawn (site/js/ui/egmodel.js: the engine's own Env run
// by ed_eg_segments) against the engine's sound: the times the graph shows
// are the times a note takes.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { engine, peaks } from './engine-api.mjs';
import { segments, scaling, Amp, Line, Pitch, useEngine } from '../site/js/ui/egmodel.js';

const rate = 48000;
useEngine((await engine(rate)).M);

// an engine with nothing but the TG's voice: no compressor (it would hold
// the level up), no effects (a reverb's tail would fill the quiet)
async function bare() {
	const E = await engine(rate);
	E.M._ed_tg_param(0, E.tgParams()['compressor.enabled'].id, 0);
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

test('the pitch EG\'s semitones are its range\'s', () => {
	const top = segments(Pitch, [99, 99, 99, 99], [99, 50, 50, 50])[0].to;
	for (const range of [8, 2, 1, 0.5])
		assert.ok(Math.abs(Pitch.semitones(top, range) - range * 6) < range * 0.1, `${range} octaves: ${Pitch.semitones(top, range)} st`);
});

test('a level by the key: the curves, and level 99 the most', () => {
	const flat = scaling([99, 39, 0, 0, 0, 0]);
	assert.equal(flat.length, 128);
	assert.ok(flat.every(v => v === 0));
	const db = scaling([89, 39, 40, 99, 3, 0]);		// (up to the left, down to the right, in straight lines)
	assert.ok(Math.abs(db[57] + 7.5) < 0.1, `at the break point ten steps down: ${db[57]}`);
	assert.equal(db[21], 0);
	assert.ok(db[80] < db[70] && db[108] < -60);
	const exp = scaling([99, 39, 0, 50, 0, 1]);
	assert.ok(exp[69] > -3 && exp[69] - exp[81] < exp[93] - exp[105], 'an exponential one falls faster and faster');
});

test('a route\'s envelope goes in a straight line, to its levels as they are', () => {
	const [up, down, , off] = segments(Line, [60, 50, 99, 50], [80, 40, 40, 0]);
	assert.ok(Math.abs(up.to - 80 / 99) < 1e-3 && Math.abs(down.to - 40 / 99) < 1e-3 && off.to < 1e-3);
	const mid = down.points[Math.floor(down.points.length / 2)];
	assert.ok(Math.abs(mid[1] - (up.to + (down.to - up.to) * mid[0] / down.seconds)) < 0.01);
});
