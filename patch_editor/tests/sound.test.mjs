// The sound (site/js/sound.js): the edit as the engine plays it. The
// engine that plays is a second instance here, called directly (in the
// browser it is in the AudioWorklet). Checked: the table waves' harmonics
// against waves.lua's (vectors/dx7.json); what a change sends (one byte
// for a voice field, a load for a new voice, one parameter for a setting
// or an effect); the tables shared; the responses; the routing by channel,
// the note filter, the velocity range, mute; and that the demo sounds.
// The responses are checked against the real Pi's (vectors/responses.json).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import createEngine from '../site/engine.mjs';
import { completeSchema } from '../site/js/schema.js';
import { dx7 } from '../site/js/dx7.js';
import { perfFiles } from '../site/js/perffile.js';
import { createSound } from '../site/js/sound.js';
import { Harmonics } from '../site/js/waves.js';

const V = JSON.parse(readFileSync(new URL('vectors/dx7.json', import.meta.url), 'utf8'));
const M = await createEngine();
M._ed_init(48000, 8, 16, 0);
const schema = completeSchema(JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')), M);
const scratch = M._malloc(16);
const D = dx7(schema, { tx81zFreq: ext => { M.HEAPU8.set(ext, scratch); return M._ed_tx81z_freq(scratch); } });
const F = perfFiles(schema, D, { tgs: 8 });
const rom = JSON.parse(readFileSync(new URL('../site/demo/rom.json', import.meta.url), 'utf8'));
const demo = () => F.read(readFileSync(new URL('../site/demo/performance.json', import.meta.url), 'utf8'), 'performance').value;

// a playing engine, and a sound on it that logs its calls
async function rig() {
	const P = await createEngine();
	P._ed_init(48000, 8, 16, 0);
	const arena = P._malloc(65536);
	const log = [];
	const call = (name, ...args) => {
		log.push([name, ...args]);
		let at = arena;
		P[`_${name}`](...args.map(a => {
			if (a === null) return 0;
			if (!ArrayBuffer.isView(a)) return a;
			const b = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
			P.HEAPU8.set(b, at);
			const p = at;
			at += (b.length + 7) & ~7;
			return p;
		}));
	};
	const sound = createSound({ schema, DX7: D, engine: M, call, tgs: 8 });
	const render = chunks => {		// the loudest sample of so many chunks
		let peak = 0;
		for (let c = 0; c < chunks; c++) {
			const p = P._ed_render() >> 2;
			for (let i = 0; i < 256; i++) peak = Math.max(peak, Math.abs(P.HEAPF32[p + i]));
		}
		return peak;
	};
	return { P, log, sound, render, calls: name => log.filter(c => c[0] === name) };
}
const param = name => {
	for (let id = 0; id < M._ed_tg_param_count(); id++) if (M.UTF8ToString(M._ed_tg_param_name(id)) === name) return id;
};

test('the table waves\' harmonics are waves.lua\'s', () => {
	assert.ok(V.harmonics.length > 0);
	for (const h of V.harmonics) {
		const got = Harmonics[h.wave](h.p1, h.p2);
		assert.equal(got.length, h.amps.length, `${h.wave} ${h.p1} ${h.p2}`);
		got.forEach((a, i) => assert.ok(Math.abs(a - h.amps[i]) < 1e-12, `${h.wave} ${h.p1} ${h.p2} harmonic ${i + 1}`));
	}
});

test('the demo sounds; a muted TG does not', async () => {
	const r = await rig();
	const edit = demo();
	r.sound.sync(edit);
	assert.equal(r.calls('ed_load_voice').length, 8);
	assert.equal(r.render(20), 0);
	r.sound.noteOn({ channel: edit.tg[0].channel }, 60, 100);
	assert.ok(r.render(40) > 0.01, 'a note sounds');
	r.sound.noteOff({}, 60);
	r.sound.panic();
	r.render(400);
	r.sound.silence([0]);
	r.sound.noteOn({ channel: edit.tg[0].channel }, 60, 100);
	assert.equal(r.calls('ed_keydown').filter(c => c[1] === 0).length, 1, 'TG 1 muted: no second note on');
});

test('a change sends what it changes, and no more', async () => {
	const r = await rig();
	const edit = demo();
	r.sound.sync(edit);
	r.log.length = 0;
	r.sound.sync(edit);
	assert.deepEqual(r.log, [], 'nothing changed: nothing sent');

	edit.tg[1].voice_data.ops[2].level = 50;
	r.sound.sync(edit);
	assert.deepEqual(r.log, [['ed_write_voice', 1, (6 - 3) * 21 + 16, 50]]);

	r.log.length = 0;
	edit.tg[1].pan = 10;
	r.sound.sync(edit);
	assert.deepEqual(r.log, [['ed_tg_param', 1, param('pan'), 10]]);

	r.log.length = 0;
	edit.tg[1].delay_ms = 12.5;
	r.sound.sync(edit);
	assert.deepEqual(r.log, [['ed_tg_param', 1, param('delay'), 1250]]);

	r.log.length = 0;
	edit.tg[1].voice_data.ops[0].on = false;
	r.sound.sync(edit);
	assert.deepEqual(r.log, [['ed_op_mask', 1, 31]]);

	r.log.length = 0;
	edit.tg[1].voice_data = structuredClone(rom.voices[0]);	// (BRASS 1: the demo's TGs share a voice)
	r.sound.sync(edit);
	assert.equal(r.calls('ed_load_voice').length, 1, 'another voice: loaded');

	r.log.length = 0;
	edit.effects.reverb.size = 0.25;
	r.sound.sync(edit);
	const set = r.calls('ed_fx_set');
	assert.equal(set.length, 1);
	assert.ok(Math.abs(r.P._ed_fx_get(set[0][1], set[0][2]) - 0.25) < 1e-6);

	r.log.length = 0;
	edit.tg[1].note_low = 40;
	r.sound.sync(edit);
	assert.deepEqual(r.log, [['ed_note_limits', 1, 40, 127, 0]]);
});

test('an operator\'s extension and its table', async () => {
	const r = await rig();
	const edit = demo();
	r.sound.sync(edit);
	r.log.length = 0;
	Object.assign(edit.tg[0].voice_data.ops[0], { wave: 'all', slope: 40, count: 6, amount_velocity: 3, eg_shift: 24 });
	Object.assign(edit.tg[1].voice_data.ops[3], { wave: 'all', slope: 40, count: 6 });
	r.sound.sync(edit);
	const ext = r.calls('ed_op_ext');
	assert.equal(ext.length, 2);
	assert.deepEqual([...ext[0][3]], [16, 40, 6, 3, 0, 0, 0, 0, 2, 0, 0, 0, 0]);
	assert.equal(r.calls('ed_wave_table').length, 1, 'one table for both');
	const tables = r.calls('ed_op_table');
	assert.deepEqual(tables.map(c => c.slice(1)), [[0, 0, 0], [1, 3, 0]]);
	const amps = r.calls('ed_wave_table')[0][2];
	assert.deepEqual([...amps].map(a => +a.toFixed(6)), Harmonics.all(40, 6).map(a => +Math.fround(a).toFixed(6)));

	r.log.length = 0;
	edit.tg[0].voice_data.ops[0].tx81z = { mode: 'fixed', coarse: 8, fine: 2, range: 3 };
	r.sound.sync(edit);
	assert.deepEqual([...r.calls('ed_op_ext')[0][3]], [16, 40, 6, 3, 2, 8, 2, 3, 2, 0, 0, 0, 0]);
	assert.ok(r.calls('ed_write_voice').length > 0, 'the DX7 frequency nearest it written too');

	// the key curve (OP2's); the voice's own, in OP1's bytes
	r.log.length = 0;
	edit.tg[0].voice_data.ops[1].key_curve = 5;
	Object.assign(edit.tg[0].voice_data, { random_pitch: 3, pitch_eg_range: 1, pitch_eg_velocity: true });
	r.sound.sync(edit);
	const ext2 = r.calls('ed_op_ext');
	assert.deepEqual(ext2.map(c => c[2]), [0, 1]);
	assert.deepEqual([...ext2[0][3]].slice(9), [0, 3, 2, 1]);
	assert.deepEqual([...ext2[1][3]].slice(9), [5, 0, 0, 0]);
});

test('responses through the engine\'s curves', async () => {
	const r = await rig();
	const soft = r.sound.response('soft'), hard = r.sound.response('hard');
	assert.equal(r.sound.response('linear'), null);
	// as the Pi makes them (vectors/responses.json: from the real Pi)
	const pi = JSON.parse(readFileSync(new URL('vectors/responses.json', import.meta.url), 'utf8')).responses;
	assert.deepEqual(Object.keys(pi).sort(), [...schema.responses.keys()].sort());
	for (const [name, t] of Object.entries(pi)) assert.deepEqual([...r.sound.response(name)], t, name);
	for (const t of [soft, hard, r.sound.response('s-curve')]) {
		assert.equal(t[0], 0);
		assert.equal(t[127], 127);
		for (let i = 1; i < 128; i++) assert.ok(t[i] >= t[i - 1], 'never down');
	}
	assert.equal(soft[16], 36);		// (its points)
	assert.equal(hard[64], 39);
	assert.ok(soft[40] > 40 && hard[40] < 40);

	const edit = demo();
	edit.tg[0].response.mod_wheel = 'hard';
	edit.tg[0].response.velocity = 'soft';
	r.sound.sync(edit);
	const resp = r.calls('ed_response').filter(c => c[1] === 0 && c[3]);
	assert.deepEqual(resp.map(c => c[2]), [0], 'the mod wheel: the engine\'s source 0');
	r.sound.noteOn({ channel: edit.tg[0].channel }, 60, 40);
	assert.equal(r.calls('ed_keydown').find(c => c[1] === 0)[3], soft[40], 'velocity through the response');
});

test('routing: channel, omni, off, note filter, velocity range', async () => {
	const r = await rig();
	const edit = demo();
	for (const tg of edit.tg) tg.channel = 'off';
	Object.assign(edit.tg[0], { channel: 3 });
	Object.assign(edit.tg[1], { channel: 'omni' });
	Object.assign(edit.tg[2], { channel: 3, note_filter: { every: 2, offset: 1 } });
	Object.assign(edit.tg[3], { channel: 3, velocity_low: 50, velocity_high: 90 });
	r.sound.sync(edit);
	const on = () => r.calls('ed_keydown').map(c => c[1]);
	r.sound.noteOn({ channel: 3 }, 60, 100);
	assert.deepEqual(on(), [0, 1], 'even note: not TG 3; velocity 100: not TG 4');
	r.log.length = 0;
	r.sound.noteOn({ channel: 3 }, 61, 70);
	assert.deepEqual(on(), [0, 1, 2, 3]);
	r.log.length = 0;
	r.sound.noteOn({ channel: 5 }, 62, 70);
	assert.deepEqual(on(), [1], 'omni only');
	r.log.length = 0;
	r.sound.noteOn({ tg: 6 }, 64, 70);
	assert.deepEqual(on(), [6], 'a TG alone, its channel off');
	r.log.length = 0;
	r.sound.noteOff({}, 61);
	assert.deepEqual(r.calls('ed_keyup').map(c => c[1]), [0, 1, 2, 3], 'off to where the note on went');
});

test('controllers: sustain, mod wheel, pitch bend; the master volume', async () => {
	const r = await rig();
	const edit = demo();
	for (const tg of edit.tg) tg.channel = 'off';
	Object.assign(edit.tg[0], { channel: 3 });
	Object.assign(edit.tg[1], { channel: 'omni' });
	r.sound.sync(edit);
	r.sound.silence([1]);
	const control = name => { for (let i = 0; ; i++) if (M.UTF8ToString(M._ed_control_name(i)) === name) return i; };
	const sustain = control('sustain'), wheel = control('mod_wheel'), refresh = control('refresh');
	r.log.length = 0;
	r.sound.control({ channel: 3 }, 'sustain', 1);
	assert.deepEqual(r.log, [['ed_control', 0, sustain, 1], ['ed_control', 1, sustain, 1]], 'muted TGs too');
	r.log.length = 0;
	r.sound.noteOn({ tg: 6 }, 60, 100);
	assert.deepEqual(r.log, [['ed_control', 6, sustain, 1], ['ed_keydown', 6, 60, 100]], 'a TG played later has it');
	r.log.length = 0;
	r.sound.control({ channel: 3 }, 'sustain', 0);
	assert.deepEqual(r.calls('ed_control').map(c => c[1]), [0, 1, 6], 'let go everywhere it was held');
	r.log.length = 0;
	r.sound.control({ channel: 3 }, 'mod_wheel', 200);
	assert.deepEqual(r.log, [['ed_control', 0, wheel, 127], ['ed_control', 0, refresh, 0],
		['ed_control', 1, wheel, 127], ['ed_control', 1, refresh, 0]]);
	r.log.length = 0;
	r.sound.control({ channel: 3 }, 'pitch_bend', -8192);
	assert.deepEqual(r.log, [['ed_tg_param', 0, param('pitch_bend'), -8192], ['ed_tg_param', 1, param('pitch_bend'), -8192]]);
	r.sound.panic();
	r.log.length = 0;
	r.sound.control({ channel: 3 }, 'pitch_bend', 0);
	r.sound.control({ channel: 3 }, 'mod_wheel', 0);
	assert.deepEqual(r.log, [], 'panic put them at rest');

	// sustained, a note let go still sounds
	const after = async held => {
		const s = await rig();
		s.sound.sync(edit);
		s.sound.control({ channel: 3 }, 'sustain', held);
		s.sound.noteOn({ channel: 3 }, 60, 100);
		s.render(40);
		s.sound.noteOff({}, 60);
		s.render(400);
		return s.render(20);
	};
	const held = await after(1), free = await after(0);
	assert.ok(held > 0.01 && held > 4 * free, `sustained ${held}, let go ${free}`);

	// the master volume: the Pi's 0-127, its gain the square
	const loud = async v => {
		const s = await rig();
		s.sound.sync(edit);
		s.sound.volume(v);
		s.render(2);			// (a chunk ramps to it)
		s.sound.noteOn({ channel: 3 }, 60, 100);
		return s.render(40);
	};
	r.log.length = 0;
	r.sound.volume(64);
	assert.deepEqual(r.log, [['ed_master_volume', 64 / 127]]);
	const full = await loud(127), half = await loud(64);
	assert.ok(Math.abs(half / full - (64 / 127) ** 2) < 0.02, `${half} / ${full}`);
	assert.equal(await loud(0), 0);
});
