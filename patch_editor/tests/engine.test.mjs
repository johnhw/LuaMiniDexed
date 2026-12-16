// The browser build of the engine: its API gives the Pi's tables, and
// notes, parameters, limits, effects and wave tables reach the sound.
// node --test patch_editor/tests/
import { test } from 'node:test';
import assert from 'node:assert/strict';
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
	assert.deepEqual(FX.map(e => e.name), ['reverb', 'dattorro', 'delay', 'chorus', 'eq']);
	assert.deepEqual(E.buses(), ['main', 'reverb', 'delay']);
	const type = fx('reverb').params.find(p => p.name === 'type');
	assert.equal(type.choices, 'plate,dattorro');
	assert.ok(fx('delay').params.some(p => p.name === 'enabled' && p.choices === 'off,on'));
});

test('the voice bytes are held to the DX7\'s ranges', () => {
	assert.equal(E.M._ed_voice_byte_max(134), 31);	// algorithm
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

// The Pi's mixer (effect_mixer.hpp) gives the left channel sin and the
// right cos of pan * pi/2: pan 0 sounds on the right, 127 on the left,
// whereas perffile.lua says 0 is left. Pinned here as the Pi has it
// (notes/patch_editor.md: reported, not changed).
test('pan moves the sound (as the Pi pans)', () => {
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
	assert.ok(zero.r > 0.01 && zero.l < zero.r * 0.01, `pan 0: left ${zero.l} right ${zero.r}`);
	assert.ok(full.l > 0.01 && full.r < full.l * 0.01, `pan 127: left ${full.l} right ${full.r}`);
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
