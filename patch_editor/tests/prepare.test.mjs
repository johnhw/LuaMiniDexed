// What a voice names and that takes long to have ready (js/prepare.js), with an engine and a clock made up: the voice
// it had plays until the new one is ready, a key passed over is not made, TGs share what they want alike, what nobody
// wants is given back once no note has it, and what fails is said. And in the worklet: made while it plays, the
// engine not asleep meanwhile.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createPrepare } from '../site/js/prepare.js';
import { coreBytes, cores } from './site.mjs';

const Steps = 5;
function rig({ fail = () => 0, sounding = () => false } = {}) {
	const log = [], told = [], made = new Map();
	let clock = 0, next = 1;
	const call = (name, ...a) => {
		if (name === 'open') {
			if (fail(a[0], 'open') < 0) return fail(a[0], 'open');
			made.set(next, { what: a[0], steps: 0 });
			log.push(`open ${a[0]}`);
			return next++;
		}
		if (name === 'step') {
			const m = made.get(a[0]);
			return fail(m.what, 'step') || ++m.steps / Steps;
		}
		if (name === 'close') {
			if (sounding(a[0])) return 0;
			log.push(`close ${made.get(a[0]).what}`);
			made.delete(a[0]);
			return 1;
		}
		log.push(name === 'ed_voice_params' ? `voice ${a[0]}: ${[...a[1]].join(' ')}` : `${name} ${a.join(' ')}`);
	};
	call.text = () => 'the reason';
	const P = createPrepare(call, { now: () => clock, tell: (t, s) => told.push([t, s.state, s.why ?? s.done]) });
	const want = (key, keep = 1000) => [{ at: 0, key, open: ['open', key], step: 'step', close: 'close', error: 'why', keep }];
	return { P, log, told, made, want,
		voice: (t, key, second = 7) => P.call('prepare', t, Float32Array.of(0, second), key ? want(key) : []),
		// (a tick takes no time by this clock: all that it may do at once)
		run(ms) { for (let i = 0; i < ms; i += 10) { clock += 10; P.tick(1); } },
		take() { return log.splice(0); } };
}

test('the voice before plays until the new one is ready; what is set meanwhile comes with it', () => {
	const r = rig();
	r.P.call('ed_tg_core', 0, 2);
	r.voice(0, 'a');
	assert.deepEqual(r.take(), ['ed_tg_core 0 2', 'voice 0: 0 7'], 'another synth\'s: this one, with what there always is');
	r.run(200);
	assert.deepEqual(r.take(), ['open a', 'voice 0: 1 7']);
	assert.deepEqual([r.told[0], r.told.at(-1)[1], r.P.busy], [[0, 'making', 0], 'ready', false]);
	r.voice(0, 'b', 8);
	r.P.call('ed_voice_param', 0, 1, 9);
	assert.deepEqual(r.take(), [], 'the one before plays on');
	r.run(200);
	assert.deepEqual(r.take(), ['open b', 'voice 0: 2 9']);
	r.P.call('ed_voice_param', 0, 1, 3);
	assert.deepEqual(r.take(), ['ed_voice_param 0 1 3']);
	r.voice(0, 'b', 4);
	assert.deepEqual(r.take(), ['voice 0: 2 4'], 'ready already: at once');
	r.run(2000);
	assert.deepEqual(r.take(), ['close a'], 'nobody wants it any more');
});

test('a key that is passed over is not made; one that is being made is given up; TGs share', () => {
	const r = rig();
	for (const key of ['a', 'b', 'c']) { r.voice(0, key); r.run(30); }
	r.voice(1, 'c');
	r.run(300);
	assert.deepEqual(r.take(), ['open c', 'voice 0: 1 7', 'voice 1: 1 7']);
	const slow = rig();
	let clock = 0;
	const log = [];
	const call = name => { log.push(name); return name === 'open' ? 1 : name === 'step' ? 0.5 : 1; };
	const P = createPrepare(call, { now: () => clock });
	P.call('prepare', 0, Float32Array.of(0), slow.want('a'));
	clock = 200;
	P.tick(1);
	P.call('ed_tg_core', 0, 0);
	P.tick(1);
	assert.deepEqual(log.filter(x => x !== 'step'), ['open', 'ed_tg_core', 'close']);
	assert.equal(P.busy, false);
});

test('what a note still sounds with is not taken from it', () => {
	let held = true;
	const r = rig({ sounding: n => n === 1 && held });
	r.voice(0, 'a');
	r.run(200);
	r.voice(0, 'b');
	r.run(3000);
	assert.equal(r.take().includes('close a'), false);
	held = false;
	r.run(20);
	assert.deepEqual(r.take(), ['close a']);
});

test('what cannot be had: the voice plays without it, and why is said; no memory: what nobody wants makes room', () => {
	const r = rig({ fail: what => (what === 'bad' ? -1 : 0) });
	r.voice(0, 'bad');
	r.run(200);
	assert.deepEqual([r.take(), r.told.at(-1)], [['voice 0: 0 7'], [0, 'failed', 'the reason']]);
	r.voice(0, 'bad', 8);
	assert.deepEqual(r.take(), ['voice 0: 0 8'], 'not tried over and over');
	const m = rig({ fail: (what, when) => (what === 'big' && when === 'open' && m.made.size ? -2 : 0) });
	m.voice(0, 'a');
	m.run(200);
	m.voice(0, 'big');
	m.run(200);
	assert.deepEqual(m.take(), ['open a', 'voice 0: 1 7', 'close a', 'open big', 'voice 0: 2 7']);
	const never = rig({ fail: () => -2 });
	never.voice(0, 'x');
	never.P.finish();
	assert.deepEqual([never.take(), never.told.at(-1)[1]], [['voice 0: 0 7'], 'failed']);
});

test('all of it at once, for who can wait', () => {
	const r = rig();
	r.voice(0, 'a');
	r.voice(1, 'b');
	r.P.finish();
	assert.deepEqual(r.take(), ['open a', 'voice 0: 1 7', 'open b', 'voice 1: 2 7']);
});

test('a file that is to be here first: asked for once, and opened when it has come; one that does not is said', () => {
	const asked = [], given = [], log = [], told = [];
	let clock = 0;
	const call = Object.assign((name, ...a) => { log.push(name); return 1; }, { text: () => '', file: (...a) => given.push(a) });
	const P = createPrepare(call, { now: () => clock, tell: (t, s) => told.push(s), need: name => asked.push(name) });
	const wants = [{ at: 0, key: 'font', open: ['open'], step: 'step', close: 'close', error: 'why', keep: 1000, file: 'a.sf2' }];
	const run = () => { clock += 200; P.tick(1); P.tick(1); };
	P.call('prepare', 0, Float32Array.of(0), wants);
	P.call('prepare', 1, Float32Array.of(0), wants);
	run(); run();
	assert.deepEqual([asked, log, P.busy, told.at(-1).loads], [['a.sf2'], [], true, true]);
	P.file('a.sf2', null, 'gone');
	assert.deepEqual([told.at(-1), P.busy], [{ state: 'failed', loads: true, why: 'gone' }, false]);
	P.call('ed_tg_core', 0, 1);
	P.call('ed_tg_core', 1, 1);
	P.call('prepare', 0, Float32Array.of(0), wants);
	run();
	assert.deepEqual(asked, ['a.sf2', 'a.sf2'], 'wanted anew: asked for again');
	P.file('a.sf2', Uint8Array.of(1, 2));
	run();
	assert.deepEqual([given, log.includes('open'), told.at(-1).state], [[['a.sf2', Uint8Array.of(1, 2)]], true, 'ready']);
	const none = createPrepare(call);
	none.call('prepare', 0, Float32Array.of(0), wants);
	none.finish();				// (nobody brings it: no waiting for ever)
	assert.equal(none.busy, false);
});

test('in the worklet: made while it plays, a little in each quantum, and the engine is not asleep', async () => {
	let Processor = null;
	Object.assign(globalThis, { sampleRate: 48000, currentTime: 0, registerProcessor: (_, c) => { Processor = c; },
		AudioWorkletProcessor: class { constructor() { this.port = { posted: [], postMessage(m) { this.posted.push(m); } }; } } });
	await import('../site/js/worklet.js');
	const some = cores.list.filter(c => c.wants?.(c.initVoice()).length);
	assert.ok(some.length > 0);
	delete globalThis.TextEncoder;			// (a worklet has none)
	const bytes = readFileSync(new URL('../site/engine.wasm', import.meta.url));
	for (const core of some) {
		const w = new Processor(), voice = core.initVoice();
		await w.start(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength), 8);
		w.port.onmessage({ data: { calls: [['ed_tg_core', 0, core.number], ['prepare', 0, Float32Array.from(core.values(voice)), core.wants(voice)]] } });
		const out = [new Float32Array(128), new Float32Array(128)];
		const last = () => w.port.posted.filter(m => m.prepared).at(-1)?.prepared[1].state;
		const from = Date.now();
		let quanta = 0;
		while (last() !== 'ready' && Date.now() - from < 20000) {
			w.process([], [out]);
			for (const m of w.port.posted.filter(m => m.need)) { assert.equal(m.sent, undefined); w.port.onmessage({ data: { file: m.need, bytes: coreBytes(m.need) } }); m.need = null; }
			if (++quanta % 20 === 0) await new Promise(r => setTimeout(r, 5));	// (the clock goes on: it waits a moment first)
		}
		assert.equal(last(), 'ready', core.Name);
		assert.ok(quanta > 20, `${core.Name}: in ${quanta} quanta`);
		assert.equal(w.port.posted.some(m => m.idle !== undefined), false);
		assert.ok(w.M._ed_voice_param_get(0, core.wants(voice)[0].at) >= 1);
	}
});
