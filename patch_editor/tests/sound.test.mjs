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
import { createCore } from '../site/js/core/core.js';
import { perfFiles } from '../site/js/perffile.js';
import { createSound } from '../site/js/sound.js';
import { gains } from '../site/js/layers.js';
import { Harmonics, Morphs, MostTables, tableSlots } from '../site/js/core/waves.js';

const V = JSON.parse(readFileSync(new URL('vectors/dx7.json', import.meta.url), 'utf8'));
const M = await createEngine();
M._ed_init(48000, 8, 16, 0);
const schema = completeSchema(JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')), M);
const core = createCore(schema, M), D = core.voices;
const F = perfFiles(schema, core, { tgs: 8 });
const rom = JSON.parse(readFileSync(new URL('../site/demo/rom.json', import.meta.url), 'utf8'));
const demo = () => F.read(readFileSync(new URL('../site/demo/performance.json', import.meta.url), 'utf8'), 'performance').value;

// a playing engine, and a sound on it that logs its calls
async function rig() {
	const P = await createEngine();
	P._ed_init(48000, 8, 16, 0);
	const arena = P._malloc(65536);
	const log = [];
	const refused = [];	// (the slots the engine would not build: one an operator plays)
	const call = (name, ...args) => {
		log.push([name, ...args]);
		let at = arena;
		const ret = P[`_${name}`](...args.map(a => {
			if (a === null) return 0;
			if (!ArrayBuffer.isView(a)) return a;
			const b = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
			P.HEAPU8.set(b, at);
			const p = at;
			at += (b.length + 7) & ~7;
			return p;
		}));
		if (name === 'ed_wave_table' && !ret) refused.push(args[0]);
	};
	const sound = createSound({ schema, core, engine: M, call, tgs: 8 });
	const render = chunks => {		// the loudest sample of so many chunks
		let peak = 0;
		for (let c = 0; c < chunks; c++) {
			const p = P._ed_render() >> 2;
			for (let i = 0; i < 256; i++) peak = Math.max(peak, Math.abs(P.HEAPF32[p + i]));
		}
		return peak;
	};
	return { P, log, refused, sound, render, calls: name => log.filter(c => c[0] === name) };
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

test('soft layers: the gains are layers.lua\'s', () => {
	assert.ok(V.fades.length > 30);
	for (const f of V.fades) {
		const got = gains(f.low, f.high, f.width, f.curve, f.first), what = `${f.low}-${f.high} ${f.width} ${f.curve}`;
		assert.equal(got === null, !f.gains, what);
		got?.forEach((g, i) => assert.ok(Math.abs(g - f.gains[i]) < 1e-6, `${what} at ${i}: ${g}, ${f.gains[i]}`));
	}
});

test('soft layers: two TGs cross over at a split; a layer by velocity', async () => {
	const r = await rig();
	const root = demo();
	for (let t = 0; t < 8; t++) root.tg[t].channel = t < 2 ? 1 : 'off';
	Object.assign(root.tg[0], { note_low: 0, note_high: 59, velocity_low: 1, velocity_high: 127, note_fade: { width: 12 } });
	Object.assign(root.tg[1], { note_low: 60, note_high: 127, velocity_low: 1, velocity_high: 127, note_fade: { width: 12 } });
	r.sound.sync(root);
	const strike = (note, velocity) => {
		const n = r.log.length;
		r.sound.noteOn({ channel: 1 }, note, velocity);
		r.sound.noteOff({ channel: 1 }, note);
		const out = [0, 0];
		for (const c of r.log.slice(n)) {
			if (c[0] === 'ed_keydown') out[c[1]] = 1;
			else if (c[0] === 'ed_keydown_soft') out[c[1]] = c[4];
		}
		return out;
	};
	const [a, b] = strike(60, 100);
	assert.ok(a > 0.6 && a < 0.7 && b > 0.7 && b < 0.8 && Math.abs(a * a + b * b - 1) < 1e-9, `${a} ${b}`);
	assert.deepEqual(strike(40, 100), [1, 0]);
	assert.deepEqual(strike(70, 100), [0, 1]);
	assert.deepEqual(r.calls('ed_note_limits').filter(c => c[1] < 2).map(c => c.slice(1, 4)).slice(-2), [[0, 0, 65], [1, 54, 127]],
		'the engine takes the keys of the fade');
	Object.assign(root.tg[0], { note_high: 127, note_fade: { width: 0 }, velocity_high: 63,
		velocity_fade: { width: 40, curve: 'linear' } });
	r.sound.sync(root);
	assert.equal(strike(40, 40)[0], 1);
	assert.ok(Math.abs(strike(40, 64)[0] - 0.4875) < 1e-9);
	assert.equal(strike(40, 100)[0], 0);

	// the engine plays it at that gain
	const loud = v => {
		r.sound.panic();
		r.render(200);
		r.sound.noteOn({ tg: 0 }, 40, v);
		return r.render(40);
	};
	root.tg[0].response = { ...root.tg[0].response, velocity: 'linear' };
	Object.assign(root.tg[0], { velocity_fade: { width: 0 }, velocity_high: 127 });
	r.sound.sync(root);
	const full = loud(64);
	Object.assign(root.tg[0], { velocity_fade: { width: 40, curve: 'linear' }, velocity_high: 63 });
	r.sound.sync(root);
	const soft = loud(64);
	assert.ok(full > 0.001 && Math.abs(soft / full - 0.4875) < 0.1, `${soft} of ${full}`);
});

test('the morph waves\' tables are waves.lua\'s', () => {
	assert.ok(V.morphs.length > 0);
	const near = (got, want, what) => {
		assert.equal(got.length, want.length, what);
		got.forEach((a, i) => assert.ok(Math.abs(a - want[i]) < 1e-8, `${what} harmonic ${i + 1}: ${a}, ${want[i]}`));
	};
	for (const h of V.morphs) {
		const tables = Morphs[h.wave];
		assert.equal(tables.length, h.tables.length, h.wave);
		h.tables.forEach(([amps, phases], i) => {
			const t = tables[i](h.p2), what = `${h.wave} ${h.p2} table ${i + 1}`;
			near(t.amps, amps, what);
			// (as angles: pi is -pi)
			if (phases) near(t.phases.map((p, k) => Math.cos(p - phases[k])), phases.map(() => 1), `${what} phases:`);
			else assert.equal(t.phases, undefined, what);
		});
	}
	assert.deepEqual(Object.keys(Morphs).sort(), [...new Set(V.morphs.map(h => h.wave))].sort());
	assert.equal(Math.max(...Object.values(Morphs).map(t => t.length)), MostTables);
});

test('table slots: shared, a morph\'s two, its own rewritten only once stopped', () => {
	const built = [];
	const t = tableSlots(3, (slot, amps, mine) => built.push([slot, amps.length, mine]));
	assert.deepEqual(t.assign(0, 0, 'czsaw', 50, 16), [0, 1]);
	assert.deepEqual(t.assign(1, 2, 'czsaw', 10, 16), [0, 1], 'the mix (p1) takes no slot of its own');
	assert.deepEqual(built, [[0, 1, false], [1, 16, false]]);
	assert.deepEqual(t.assign(2, 0, 'czdouble', 0, 7), [0, 2], 'the sine is one for all');
	assert.deepEqual(t.assign(2, 1, 'czpulse', 0, 7), [0], 'no slot left for its second');
	t.release(2, 1);
	// (0, 0) to a plain table: slots 0 and 1 are (1, 2)'s, 0 and 2 (2, 0)'s
	assert.deepEqual(t.assign(0, 0, 'all', 40, 6), [], 'every slot played: a sine');
	t.release(1, 2);
	built.length = 0;
	assert.deepEqual(t.assign(0, 0, 'all', 40, 6), [1]);
	assert.deepEqual(built, [[1, 6, false]]);
	// its own table, the only one free, rewritten: build hears so
	assert.deepEqual(t.assign(0, 0, 'all', 41, 6), [1]);
	assert.deepEqual(built.at(-1), [1, 6, true]);
});

test('table slots: a long morph\'s, and fewer when they run out', () => {
	let built = [];
	const t = tableSlots(11, (slot, amps, mine, phases) => built.push([slot, mine, phases?.length]));
	const one = t.assign(0, 0, 'pdsaw', 0, 16);
	assert.deepEqual(one, [0, 1, 2, 3, 4, 5, 6, 7]);
	assert.deepEqual(built[0], [0, false, undefined], 'the sine');
	assert.deepEqual(built[7], [7, false, 16], 'with its phases');
	assert.deepEqual(t.assign(0, 1, 'pdsaw', 99, 16), one, 'shared');
	assert.deepEqual(t.assign(0, 2, 'pdsquare', 0, 16), [0, 8, 9, 10], 'the sine and the 3 left');
	t.release(0, 1); t.release(0, 2);
	built = [];
	assert.equal(t.assign(0, 0, 'wsodd', 0, 16).length, 8, 'its own rewritten');
	assert.equal(built.filter(b => b[1]).length, 1, 'stopped once');
});

test('a morph wave\'s missing parameter takes no slot of its own', () => {
	let built = 0;
	const t = tableSlots(4, () => built++);
	assert.deepEqual(t.assign(0, 0, 'czdouble', 0, 7), [0, 1]);
	assert.deepEqual(t.assign(0, 1, 'czdouble', 0, 3), [0, 1], 'a leftover p2 ignored');
	assert.equal(built, 2);
});

test('every slot played: an operator\'s own table rewritten, stopped first', async () => {
	const r = await rig();
	const edit = demo();
	const slots = M._ed_table_slots();
	let n = 0;
	// (each a morph's 7 tables past the sine)
	const shapes = ['pdsaw', 'pdsquare', 'pdpulse'];
	for (const tg of edit.tg) for (const o of tg.voice_data.ops) { Object.assign(o, { wave: shapes[n % 3], amount: 50, count: 1 + (n / 3 | 0) }); n++; }
	assert.ok(7 * n > slots, 'more tables than slots');
	r.sound.sync(edit);
	assert.deepEqual(r.refused, []);
	r.log.length = 0;
	Object.assign(edit.tg[0].voice_data.ops[0], { wave: 'all', slope: 98, count: 6 });
	r.sound.sync(edit);
	assert.deepEqual(r.refused, [], 'its own slot built');
	assert.equal(r.calls('ed_op_tables').at(-1)[4], 1, 'it plays one');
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
	edit.tempo = 90;
	(edit.effects.delay ??= {}).sync_left = '1/8d';
	r.sound.sync(edit);
	assert.deepEqual(r.calls('ed_fx_tempo'), [['ed_fx_tempo', 90]]);
	const sync = r.calls('ed_fx_set');
	assert.deepEqual([sync.length, r.P._ed_fx_get(sync[0][1], sync[0][2])], [1, 8]);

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
	const tables = r.calls('ed_op_tables');
	assert.deepEqual(tables.map(c => [c[1], c[2], [...c[3]], c[4]]), [[0, 0, [0], 1], [1, 3, [0], 1]]);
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

// TG 1 alone, OP1 alone (a carrier on algorithm 32), its oscillators in sync:
// the samples of a note
async function oneOp(set) {
	const r = await rig();
	const edit = demo();
	const tg = edit.tg[0], v = tg.voice_data;
	Object.assign(tg, { channel: 1, phase: 'sync', cutoff: 99, resonance: 0 });
	v.algorithm = 32;
	v.feedback = 0;
	v.ops.forEach((o, i) => { o.level = i === 0 ? 99 : 0; });
	for (let t = 1; t < 8; t++) edit.tg[t].channel = 'off';
	set(edit);
	r.sound.sync(edit);
	r.sound.noteOn({ channel: 1 }, 57, 100);
	const out = [];
	for (let c = 0; c < 40; c++) {
		const p = r.P._ed_render() >> 2;
		for (let i = 0; i < 256; i++) out.push(r.P.HEAPF32[p + i]);
	}
	return { r, out };
}
const rms = a => Math.sqrt(a.reduce((s, x) => s + x * x, 0) / a.length);
const diff = (a, b) => rms(a.map((x, i) => x - b[i])) / rms(b);

test('a morph wave plays: the sine at mix 0, its shape at 99', async () => {
	const op = (wave, amount) => e => Object.assign(e.tg[0].voice_data.ops[0], { wave, amount, count: 16 });
	const sine = (await oneOp(op('W1', 0))).out;
	const m0 = await oneOp(op('czsaw', 0)), m99 = await oneOp(op('czsaw', 99));
	assert.equal(m99.r.calls('ed_op_tables').filter(c => c[4] === 2).length, 1, 'two tables');
	assert.ok(rms(sine) > 0.01, 'it sounds');
	assert.ok(diff(m0.out, sine) < 0.02, `mix 0: the sine (${diff(m0.out, sine)})`);
	assert.ok(diff(m99.out, sine) > 0.2, `mix 99: not the sine (${diff(m99.out, sine)})`);
});

test('a long morph plays: the sine at mix 0, brighter all the way', async () => {
	const op = (wave, amount) => e => Object.assign(e.tg[0].voice_data.ops[0], { wave, amount, count: 16 });
	const sine = (await oneOp(op('W1', 0))).out;
	// how much of it moves from sample to sample, of its level: its brightness
	const bright = a => rms(a.slice(1).map((x, i) => x - a[i])) / rms(a);
	let last = 0;
	for (const amount of [0, 14, 28, 42, 57, 71, 85, 99]) {
		const m = await oneOp(op('pdsaw', amount));
		assert.ok(m.r.calls('ed_op_tables').some(c => c[4] === 8), '8 tables');
		if (!amount) assert.ok(diff(m.out, sine) < 0.02, `mix 0: the sine (${diff(m.out, sine)})`);
		assert.ok(bright(m.out) > last, `mix ${amount}: ${bright(m.out)}, after ${last}`);
		last = bright(m.out);
	}
});

test('the overdrive: sent, heard, and its level made up', async () => {
	const off = await oneOp(() => {});
	const zero = await oneOp(e => { e.tg[0].overdrive = 0; });
	const on = await oneOp(e => { e.tg[0].overdrive = 20; });
	const sent = r => r.calls('ed_tg_param').filter(c => c[1] === 0 && c[2] === param('overdrive')).map(c => c[3]);
	assert.deepEqual(sent(on.r), [20]);
	assert.equal(diff(zero.out, off.out), 0, '0 dB: the same samples');
	assert.ok(diff(on.out, off.out) > 0.1, `20 dB: not the same (${diff(on.out, off.out)})`);
	const louder = 20 * Math.log10(rms(on.out) / rms(off.out));
	assert.ok(Math.abs(louder) < 8, `about as loud (${louder} dB)`);
});

test('the filter modes: sent, and heard', async () => {
	const f = filter => e => Object.assign(e.tg[0], { cutoff: 40, resonance: 60 }, filter ? { filter } : {});
	const classic = await oneOp(f(null));
	const ladder = await oneOp(f({ mode: 'ladder', drive: 30, poles: 2 }));
	const svf = await oneOp(f({ mode: 'svf' }));
	const high = await oneOp(f({ mode: 'svf', output: 'highpass' }));
	const sent = (r, name) => r.calls('ed_tg_param').filter(c => c[1] === 0 && c[2] === param(name)).map(c => c[3]);
	assert.deepEqual(sent(ladder.r, 'filter.mode'), [2]);
	assert.deepEqual(sent(ladder.r, 'filter.drive'), [30]);
	assert.deepEqual(sent(ladder.r, 'filter.poles'), [2]);
	assert.deepEqual(sent(svf.r, 'filter.mode'), [1]);
	assert.deepEqual(sent(high.r, 'filter.output'), [2]);
	const level = `${rms(classic.out)} ${rms(ladder.out)} ${rms(svf.out)} ${rms(high.out)}`;
	assert.ok(rms(classic.out) > 0.005 && rms(ladder.out) > 0.005 && rms(svf.out) > 0.005, `they sound (${level})`);
	assert.ok(diff(ladder.out, classic.out) > 0.1, 'the ladder is not the classic filter');
	assert.ok(diff(svf.out, classic.out) > 0.1, 'the svf is not the classic filter');
	assert.ok(rms(high.out) < rms(svf.out) / 10, `a 220 Hz sine through a low highpass: much quieter (${level})`);
});
