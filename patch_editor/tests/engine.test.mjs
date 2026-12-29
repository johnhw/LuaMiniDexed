// The browser build of the engine: its API gives the Pi's tables, and
// notes, parameters, limits, effects and wave tables reach the sound.
// node --test patch_editor/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { engine, peaks, ROM } from './engine-api.mjs';

const E = await engine();
const P = E.tgParams();
const FX = E.effects();
const fx = name => FX.find(e => e.name === name);
const fxParam = (e, name) => fx(e).params.findIndex(p => p.name === name);

function quiet() {
	E.M._ed_panic();
	for (const e of FX) {
		const enabled = fxParam(e.name, 'enabled');
		if (enabled >= 0) E.M._ed_fx_set(e.id, enabled, 0);
	}
	E.M._ed_fx_clear();
	peaks(E, 20);
}

test('the TG parameters are tgparam.h\'s', () => {
	assert.equal(P.volume.max, 127);
	assert.equal(P.pan.default, 64);
	assert.equal(P['pitch_bend.range'].max, 12);
	assert.equal(P['mod_wheel.pitch'].default, 1);
	assert.equal(P.polyphony.max, 64);
	assert.ok(Object.keys(P).length >= 30);
});

test('the effects are effects.cpp\'s', () => {
	const table = readFileSync(new URL('../../src/core/effects.cpp', import.meta.url), 'utf8');
	assert.deepEqual(FX.map(e => e.name), [...table.matchAll(/\n\t\{ "(\w+)", "[\w.]+", (?:true|false),/g)].map(m => m[1]));
	assert.ok(FX.length >= 9);
	assert.deepEqual(E.buses(), ['main', 'reverb', 'delay']);
	const type = fx('reverb').params.find(p => p.name === 'type');
	assert.equal(type.choices, 'plate,dattorro');
	assert.ok(fx('delay').params.some(p => p.name === 'enabled' && p.choices === 'off,on'));
	// the master compressor: off until enabled, the TGs' compressor's settings
	const on = fx('compressor').params.find(p => p.name === 'enabled');
	assert.equal(on.default, 0);
	assert.deepEqual(fx('compressor').params.map(p => p.name),
		['pre_gain', 'threshold', 'ratio', 'attack', 'release', 'enabled']);
	for (const name of ['pre_gain', 'threshold', 'ratio', 'attack', 'release']) {
		const p = fx('compressor').params.find(p => p.name === name);
		const t = P[`compressor.${name}`];
		assert.deepEqual([t.min, t.max], [p.min, p.max], name);
	}
});

test('the voice bytes are held to the DX7\'s ranges', () => {
	assert.equal(E.M._ed_voice_byte_max(134), 127);	// algorithm (33-128: a script's)
	assert.equal(E.M._ed_voice_byte_max(135), 7);	// feedback
	assert.equal(E.M._ed_voice_byte_max(20), 14);	// OP6 detune
	assert.equal(E.M._ed_voice_byte_max(156), 0);	// past the voice
});

test('a note sounds and stops', () => {
	quiet();
	E.loadVoice(0, ROM[10]);				// 11: E.PIANO 1
	E.M._ed_keydown(0, 60, 100);
	const on = peaks(E, 40);
	assert.ok(on.l > 0.01 && on.r > 0.01, `sounds: ${on.l}`);
	E.M._ed_keyup(0, 60);
	E.M._ed_panic();
	peaks(E, 40);				// (the TG's filter settles over ~100 ms)
	const off = peaks(E, 10);
	assert.ok(off.l < 1e-4, `silent after panic: ${off.l}`);
});

// A TG's output delay, changed while it sounds, crossfades (synthengine.cpp
// DelayTG): no step bigger than the note's own. Before, it jumped: the step
// was 6 times the note's.
test('changing a TG\'s delay does not click', () => {
	quiet();
	E.M._ed_tg_param(0, P.delay.id, 0);
	E.loadVoice(0, ROM[10]);				// 11: E.PIANO 1
	E.M._ed_keydown(0, 60, 100);
	const left = [];
	const grab = n => { for (let c = 0; c < n; c++) { const b = E.render(); for (let i = 0; i < b.length; i += 2) left.push(b[i]); } };
	const step = (a, b) => { let m = 0; for (let i = a + 1; i < b; i++) m = Math.max(m, Math.abs(left[i] - left[i - 1])); return m; };
	grab(30);
	const at = left.length;
	E.M._ed_tg_param(0, P.delay.id, 137);		// 1.37 ms
	grab(30);
	E.M._ed_keyup(0, 60);
	E.M._ed_tg_param(0, P.delay.id, 0);
	const steady = step(at - 600, at);
	assert.ok(steady > 0.005, `sounds: ${steady}`);
	assert.ok(step(at - 1, at + 600) < 1.5 * steady, `${step(at - 1, at + 600)} against ${steady}`);
});

// The voice's transpose changed while a key is down: its key up still
// finds the note (cores/dexed/synth_dexed, keys). Before, the note stuck.
test('a key up after a change of transpose releases the note', () => {
	quiet();
	E.loadVoice(0, ROM[0]);				// 1: BRASS 1, which sustains
	E.M._ed_keydown(0, 60, 100);
	peaks(E, 20);
	E.M._ed_write_voice(0, 144, 36);		// transpose: up an octave
	E.M._ed_keyup(0, 60);
	E.M._ed_write_voice(0, 144, 24);
	peaks(E, 1000);
	const off = peaks(E, 10);
	assert.ok(off.l < 1e-4, `released: ${off.l}`);
});

// Pan 0 is left, 127 right (effect_mixer.hpp; it was the other way round
// before 16 December 2026)
test('pan 0 is left, 127 right', () => {
	const side = pan => {
		quiet();
		E.loadVoice(0, ROM[0]);
		E.M._ed_tg_param(0, P.pan.id, pan);
		peaks(E, 2);				// the pan's ramp
		E.M._ed_keydown(0, 60, 100);
		const p = peaks(E, 40);
		E.M._ed_panic();
		return p;
	};
	const zero = side(0), full = side(127);
	E.M._ed_tg_param(0, P.pan.id, 64);
	assert.ok(zero.l > 0.01 && zero.r < zero.l * 0.01, `pan 0: left ${zero.l} right ${zero.r}`);
	assert.ok(full.r > 0.01 && full.l < full.r * 0.01, `pan 127: left ${full.l} right ${full.r}`);
});

test('note limits keep a note out', () => {
	quiet();
	E.loadVoice(0, ROM[0]);
	E.M._ed_note_limits(0, 70, 127, 0);
	E.M._ed_keydown(0, 60, 100);
	const p = peaks(E, 20);
	E.M._ed_keydown(0, 72, 100);
	const inside = peaks(E, 20);
	E.M._ed_note_limits(0, 0, 127, 0);
	E.M._ed_panic();
	assert.ok(p.l < inside.l * 1e-3, `below the limit: ${p.l}`);
	assert.ok(inside.l > 0.01, `inside: ${inside.l}`);
});

test('the reverb rings after the note', () => {
	quiet();
	E.loadVoice(0, ROM[0]);
	E.M._ed_fx_set(fx('reverb').id, fxParam('reverb', 'enabled'), 1);
	E.M._ed_tg_param(0, P.reverb_send.id, 99);
	E.M._ed_keydown(0, 60, 127);
	peaks(E, 40);
	E.M._ed_panic();			// the TG silent: what is left is the reverb's
	peaks(E, 2);
	const tail = peaks(E, 10);
	assert.ok(tail.l > 1e-4, `a tail: ${tail.l}`);
	E.M._ed_fx_set(fx('reverb').id, fxParam('reverb', 'enabled'), 0);
	E.M._ed_fx_clear();
});

test('the route takes the default form', () => {
	const steps = [[3, 0, 0], [2, 2, 0], [0, 1, 0], [4, 0, 0]];	// chorus, delay, reverb, eq
	assert.equal(E.M._ed_fx_route(E.bytes(steps.flat()), steps.length), 1);
	assert.equal(E.M._ed_fx_route(E.bytes([9, 0, 0]), 1), 0);	// no such effect
});

test('a wave table is built', () => {
	assert.equal(E.M._ed_table_slots(), 64);
	const amps = E.floats([1, 0.5, 0.25]), phases = E.floats([0, 0, 0], 3072);
	assert.equal(E.M._ed_wave_table(0, amps, phases, 3), 1);
	assert.equal(E.M._ed_wave_table(0, amps, phases, 0), 0);	// no harmonics
});

// As tests/lua/voiceload.lua on the Pi: the voice's refresh after a load
// used to put a note struck before the next render at its sustain level
// (E.PIANO 1's carriers: 0)
test('a note struck right after a voice load plays from its attack', () => {
	quiet();
	for (let round = 0; round < 3; round++) {
		E.loadVoice(0, ROM[10]);
		E.M._ed_keydown(0, 60, 100);
		const p = peaks(E, 10);
		E.M._ed_panic();
		peaks(E, 40);
		assert.ok(p.l > 0.05, `round ${round}: ${p.l}`);
	}
});
