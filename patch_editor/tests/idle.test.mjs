// An open editor at rest costs next to nothing: the worklet (site/js/
// worklet.js) stops running the engine after a second of silence, and the
// page (site/js/audio.js) then suspends the AudioContext, waking it at the
// next call, key or click. Checked here with the browser's parts stood in:
// the worklet's globals (AudioWorkletProcessor, registerProcessor,
// sampleRate, currentTime) and a fake AudioContext, with node's mock timers.
import { test, mock } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

// The worklet's globals, then the worklet: it registers its class
let Processor = null;
globalThis.sampleRate = 48000;
globalThis.currentTime = 0;
globalThis.AudioWorkletProcessor = class { constructor() { this.port = { posted: [], postMessage(m) { this.posted.push(m); } }; } };
globalThis.registerProcessor = (name, cls) => { Processor = cls; };
await import('../site/js/worklet.js');

const Quantum = 128;
const quantaPerSecond = Math.ceil(48000 / Quantum);

async function worklet() {
	const w = new Processor();
	const bytes = readFileSync(new URL('../site/engine.wasm', import.meta.url));
	await w.start(bytes.buffer.slice(bytes.byteOffset, bytes.byteOffset + bytes.byteLength), 8);
	let renders = 0;
	const render = w.M._ed_render;
	w.M._ed_render = () => { renders++; return render(); };
	const out = [new Float32Array(Quantum), new Float32Array(Quantum)];
	return {
		w,
		renders: () => renders,
		idles: () => w.port.posted.filter(m => m.idle !== undefined).length,
		run(n) {
			let loud = 0;
			for (let i = 0; i < n; i++) {
				out[0].fill(0); out[1].fill(0);
				w.process([], [out]);
				globalThis.currentTime += Quantum / 48000;
				loud = Math.max(loud, ...out[0].map(Math.abs));
			}
			return loud;
		},
		send: data => w.port.onmessage({ data }),
	};
}

test('worklet: asleep after a second of silence, the engine not run', async () => {
	const k = await worklet();
	k.run(quantaPerSecond - 2);
	assert.equal(k.idles(), 0, 'not yet');
	k.run(4);
	assert.equal(k.idles(), 1, 'told the page');
	assert.deepEqual(k.w.port.posted.at(-1), { idle: 0 }, 'and that no calls had come');
	const before = k.renders();
	k.run(500);
	assert.equal(k.renders(), before, 'asleep: no render');
	assert.equal(k.idles(), 1, 'told once');
});

test('worklet: a call wakes it, and a note keeps it awake while it sounds', async () => {
	const k = await worklet();
	k.run(quantaPerSecond + 2);
	assert.equal(k.idles(), 1);
	k.send({ calls: [['ed_keydown', 0, 69, 100]] });
	const before = k.renders();
	const loud = k.run(3 * quantaPerSecond);
	assert.equal(k.renders() - before, 3 * quantaPerSecond, 'every quantum rendered while the note is held');
	assert.ok(loud > 0.01, 'and heard');
	assert.equal(k.idles(), 1, 'not asleep while it sounds');
	k.send({ calls: [['ed_keyup', 0, 69]] });
	k.run(20 * quantaPerSecond);
	assert.equal(k.idles(), 2, 'asleep again once the note has died away');
});

test('worklet: a batch waiting for its time keeps it awake, and plays', async () => {
	const k = await worklet();
	k.run(quantaPerSecond + 2);
	const at = globalThis.currentTime + 2;		// two seconds on
	k.send({ at, calls: [['ed_keydown', 0, 60, 100]] });
	const quiet = k.run(2 * quantaPerSecond - 4);
	assert.equal(quiet, 0, 'silence until its time');
	assert.equal(k.idles(), 1, 'awake while it waits');
	assert.ok(k.run(quantaPerSecond) > 0.01, 'then the note');
	k.send({ calls: [['ed_keyup', 0, 60]] });
});

// audio.js with a fake AudioContext
class FakeContext {
	constructor() { this.state = 'running'; this.listeners = []; this.currentTime = 0; this.audioWorklet = { addModule: async () => {} }; this.destination = {}; }
	addEventListener(e, fn) { if (e === 'statechange') this.listeners.push(fn); }
	set(s) { this.state = s; for (const fn of this.listeners) fn(); }
	suspend() { this.set('suspended'); return Promise.resolve(); }
	resume() { this.set('running'); return Promise.resolve(); }
}
let node = null;
globalThis.AudioContext = FakeContext;
globalThis.AudioWorkletNode = class { constructor() { node = this; this.port = { sent: [], postMessage(m) { this.sent.push(m); }, onmessage: null }; } connect() {} };
globalThis.fetch = async () => ({ arrayBuffer: async () => new ArrayBuffer(8) });
const { startAudio } = await import('../site/js/audio.js');

async function page() {
	const a = startAudio({ tgs: 8 });
	await new Promise(r => setImmediate(r));
	await new Promise(r => setImmediate(r));
	node.port.onmessage({ data: { started: 48000 } });
	await a.started;
	const heard = () => node.port.sent.filter(m => m.calls).length;
	return { a, heard, idle: (n = heard()) => node.port.onmessage({ data: { idle: n } }), sent: () => node.port.sent };
}

test('audio: suspended a while after the worklet sleeps; still "on"; a call wakes it', async () => {
	mock.timers.enable({ apis: ['setTimeout'] });
	try {
		const { a, idle, sent } = await page();
		let changes = 0;
		a.onChange(() => changes++);
		idle();
		mock.timers.tick(4000);
		assert.equal(a.context.state, 'running', 'not yet');
		mock.timers.tick(1500);
		assert.equal(a.context.state, 'suspended', 'suspended');
		assert.equal(a.on, true, 'the sound is still on');
		assert.ok(changes > 0, 'told');
		a.call('ed_keydown', 0, 60, 100);
		assert.equal(a.context.state, 'running', 'a call resumes it');
		await new Promise(r => queueMicrotask(r));
		assert.deepEqual(sent().at(-1), { calls: [['ed_keydown', 0, 60, 100]] }, 'and is sent');
		idle();
		a.call('ed_keyup', 0, 60);
		mock.timers.tick(10000);
		assert.equal(a.context.state, 'running', 'a call in the wait cancels the sleep');
	} finally { mock.timers.reset(); }
});

test('audio: a note sent as the worklet says it sleeps is not cut off', async () => {
	mock.timers.enable({ apis: ['setTimeout'] });
	try {
		const { a, idle, heard } = await page();
		const before = heard();
		a.call('ed_keydown', 0, 60, 100);
		idle(before);				// (said before the note is sent)
		await new Promise(r => queueMicrotask(r));
		idle(before);				// (and before it arrives)
		mock.timers.tick(10000);
		assert.equal(a.context.state, 'running', 'the note plays on');
		idle();
		mock.timers.tick(10000);
		assert.equal(a.context.state, 'suspended', 'and once it has heard of it, it sleeps');
	} finally { mock.timers.reset(); }
});

test('worklet: an engine that does not start is told of', async () => {
	const w = new Processor();
	w.port.onmessage({ data: { wasm: new ArrayBuffer(8), tgs: 8 } });
	for (let i = 0; i < 100 && !w.port.posted.length; i++) await new Promise(r => setTimeout(r, 10));
	assert.match(w.port.posted[0]?.error ?? '', /^the engine did not start: ./);
});

test('audio: a key or click while it rests leaves the countdown, and wakes it to sleep again', async () => {
	mock.timers.enable({ apis: ['setTimeout'] });
	try {
		const { a, idle } = await page();
		idle();
		mock.timers.tick(3000);
		a.wake();				// (a click: nothing played)
		mock.timers.tick(2500);
		assert.equal(a.context.state, 'suspended', 'a click in the wait does not stop it');
		await a.wake();
		assert.equal(a.context.state, 'running', 'a click wakes it');
		mock.timers.tick(5500);
		assert.equal(a.context.state, 'suspended', 'and, nothing played, it sleeps again');
	} finally { mock.timers.reset(); }
});

test('audio: off stays off; a MIDI file playing keeps it awake; wake() before a key', async () => {
	mock.timers.enable({ apis: ['setTimeout'] });
	try {
		const { a, idle } = await page();
		a.setOn(false);
		assert.equal(a.on, false);
		a.call('ed_keydown', 0, 60, 100);
		assert.equal(a.context.state, 'suspended', 'a call does not turn it back on');
		await new Promise(r => queueMicrotask(r));	// (sent)
		a.setOn(true);
		assert.equal(a.context.state, 'running');

		let playing = true;
		a.keepAwake(() => playing);
		idle();
		mock.timers.tick(10000);
		assert.equal(a.context.state, 'running', 'kept awake while playing');
		playing = false;
		idle();
		mock.timers.tick(10000);
		assert.equal(a.context.state, 'suspended');
		await a.wake();
		assert.equal(a.context.state, 'running', 'wake() resumes it');
	} finally { mock.timers.reset(); }
});

test('worklet: more than can be played in time is said, once, and that it is past', async () => {
	const k = await worklet();
	let clock = 0, takes = 2.5;		// (ms of each quantum's 2.67)
	k.w.now = () => clock;
	const work = k.w.work.bind(k.w);
	k.w.work = out => { clock += takes; return work(out); };
	const late = () => k.w.port.posted.filter(m => m.late !== undefined).map(m => m.late);
	k.run(quantaPerSecond);
	assert.deepEqual(late(), [true]);
	takes = 2;
	k.run(quantaPerSecond);
	assert.deepEqual(late(), [true], 'not to and fro');
	takes = 0.5;
	k.run(2 * quantaPerSecond);
	assert.deepEqual(late(), [true, false]);
});
