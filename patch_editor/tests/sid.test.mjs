// What of the core sid is its own in the editor (src/cores/sid/editor/code.js): the filter's curve is what the engine's
// filter does. A noise goes through it, and past it; what is between the two is held to the curve.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import createEngine from '../site/engine.mjs';
import { drawings, response } from '../site/cores/sid.js';

const d = JSON.parse(readFileSync(new URL('../site/cores/sid.json', import.meta.url), 'utf8'));

// The sound of a second of noise, by the parameters set (names as the engine has them), once it is steady
async function noise(set) {
	const M = await createEngine();
	M._ed_init(48000, 1, 16, 0);
	let core = 0, p;
	while (M.UTF8ToString(M._ed_core_name(core)) !== d.name) core++;
	M._ed_tg_core(0, core);
	const names = [];
	while ((p = M._ed_core_param_name(core, names.length))) names.push(M.UTF8ToString(p));
	const all = { 'osc1.wave': 8, 'osc1.coarse': 36, 'osc1.sustain': 15, 'osc2.wave': 0, 'osc3.wave': 0, 'filter.low': 0, 'filter.band': 0, 'filter.high': 0, ...set };
	for (const [name, v] of Object.entries(all)) { assert.ok(names.includes(name), name); M._ed_voice_param(0, names.indexOf(name), v); }
	for (let i = 0; i < M._ed_tg_param_count(); i++) if (/_send$/.test(M.UTF8ToString(M._ed_tg_param_name(i)))) M._ed_tg_param(0, i, 0);
	for (let c = 0; c < 10; c++) M._ed_render();
	M._ed_keydown(0, 60, 127);
	for (let c = 0; c < 100; c++) M._ed_render();
	const out = new Float64Array(48000);
	for (let i = 0; i < out.length; i += 128) { const q = M._ed_render() >> 2; for (let k = 0; k < 128 && i + k < out.length; k++) out[i + k] = M.HEAPF32[q + 2 * k]; }
	return { out, M };
}
// The power in a band of 9 frequencies about hz
function power(x, hz) {
	let sum = 0;
	for (let j = -4; j <= 4; j++) {
		const w = 2 * Math.PI * Math.round(hz * 2 ** (j / 60)) / 48000;
		let re = 0, im = 0;
		for (let i = 0; i < x.length; i++) {
			const v = x[i] * (0.5 - 0.5 * Math.cos(2 * Math.PI * i / x.length));
			re += v * Math.cos(w * i);
			im += v * Math.sin(w * i);
		}
		sum += re * re + im * im;
	}
	return sum;
}

// (between two points of the drawing, as its line goes)
function curveAt(points, f) {
	const i = Math.max(1, points.findIndex(p => p[0] >= f)), [a, b] = [points[i - 1], points[i]];
	return 10 ** ((a[1] + (b[1] - a[1]) * Math.log(f / a[0]) / Math.log(b[0] / a[0])) / 20);
}

test('the filter\'s curve is what the filter does, on both chips', async t => {
	const { out: past, M } = await noise({ 'osc1.filter': 0 });
	const native = (name, ...a) => M[`_${name}`](...a);
	let apart = 0;
	for (const [chip, cutoff, resonance, low, band, high] of [['6581', 900, 0, 1, 0, 0], ['6581', 1300, 15, 1, 0, 0], ['8580', 700, 8, 0, 1, 0],
		['8580', 400, 15, 0, 0, 1], ['6581', 1100, 10, 1, 0, 1], ['8580', 1000, 12, 1, 1, 0]]) {
		const { out } = await noise({ 'osc1.filter': 1, chip: chip === '8580' ? 1 : 0, 'filter.cutoff': cutoff, 'filter.resonance': resonance,
			'filter.low': low, 'filter.band': band, 'filter.high': high });
		const get = path => ({ chip, 'filter.cutoff': cutoff, 'filter.resonance': resonance, 'filter.low': !!low, 'filter.band': !!band, 'filter.high': !!high })[path];
		const { points } = drawings.filter.curve(get, native), hz = native('md_sid_cutoff', chip === '8580' ? 1 : 0, cutoff);
		assert.ok(hz > 100 && hz < 20000, `${hz}`);
		for (const f of [200, 500, 1000, 2000, 4000, 8000, hz]) {
			// (over the band that is measured: a notch is narrower)
			const drawn = 10 * Math.log10([-4, -3, -2, -1, 0, 1, 2, 3, 4].reduce((a, j) => a + curveAt(points, f * 2 ** (j / 60)) ** 2, 0) / 9);
			const is = 10 * Math.log10(power(out, f) / power(past, f));
			if (drawn < -30) continue;
			// (deep down, in a notch or far past the cutoff, what is heard is told less well)
			const near = drawn > -15 ? 0.7 : 2;
			if (near < 1) apart = Math.max(apart, Math.abs(is - drawn));
			assert.ok(Math.abs(is - drawn) < near, `${chip}, cutoff ${cutoff} (${hz} Hz), resonance ${resonance}, ${[low, band, high]}: ${is.toFixed(1)} dB at ${f} Hz, drawn at ${drawn.toFixed(1)}`);
		}
	}
	t.diagnostic(`at the most ${apart.toFixed(2)} dB apart`);
	assert.ok(apart > 0);
	assert.ok(Math.abs(response(1000, 0, { low: true }, 1000) - 0.707) < 0.01);
});
