// worklet.js: the engine that plays, in an AudioWorklet (audio.js starts
// it). The page sends the engine's wasm bytes once ({ wasm, tgs }), then
// batches of calls ({ calls: [[name, ...args], ...] }), taken between
// chunks in the order sent; calls that come before the engine has started
// wait for it. A batch with a time ({ calls, at }: the AudioContext's
// seconds) waits for the quantum it falls in (timeline.js); { cancel: true }
// drops those waiting (running their note offs and controllers). { ask,
// voices: true } is answered with { answer: ask, voices: [the notes each
// TG has sounding] }. An argument is as enginecall.js has it. Each 128-frame quantum
// is one ed_render, but while asleep: after a second of silence (every
// sample under Quiet, no note sounding, no batch waiting) the engine is not
// run and the quanta are silence, until the next message with calls; going
// to sleep is told to the page ({ idle: how many messages with calls have
// come }), which may then suspend the AudioContext (audio.js), unless it has
// sent another since. An engine that does not start is told as { error }.
// What takes long to have ready (a synth's wave: prepare.js) is made a little in each quantum, and how far it is
// is told as { prepared: [TG, state] }; the engine does not sleep meanwhile.
// A file that this needs is asked of the page ({ need: name }), as nothing can be fetched here: { file: name, bytes }, or why.
// If its work takes so much of the time that it is about to come too late, or does, it says { late: true }, and
// { late: false } once that is past.

import createEngine from '../engine.mjs';
import { caller } from './enginecall.js';
import { createPrepare } from './prepare.js';
import { createTimeline } from './timeline.js';

const Quiet = 1e-5;			// a sample this small is silence (-100 dB)
const QuietSeconds = 1;			// silence this long, then asleep
const PrepareMs = 0.7;			// of a quantum's 2.7
const Window = 0.5;			// s: the time that the work takes is told over this long, once it is
const Much = 0.85, Fine = 0.6;		// more than this part of it: too much for the browser; until it is less than that

class Engine extends AudioWorkletProcessor {
	constructor() {
		super();
		this.M = null;
		this.waiting = [];
		this.timeline = createTimeline(calls => this.run(calls));
		this.quiet = 0;			// quanta of silence in a row
		this.asleep = false;
		this.heard = 0;			// messages with calls
		this.now = globalThis.performance ? () => performance.now() : () => Date.now();	// (some browsers have only this one here:
							// to a ms, but right in the mean)
		this.spent = this.quanta = 0;	// of the window now: ms of work, and its quanta
		this.late = false;
		this.port.onmessage = ({ data }) => {
			if (data.calls) { this.heard++; this.wake(); }
			if (data.wasm) this.start(data.wasm, data.tgs);
			else if (data.cancel) { if (this.M) this.timeline.cancel(); }
			else if (data.file) this.prepare.file(data.file, data.bytes, data.why);
			else if (data.ask !== undefined) this.port.postMessage({ answer: data.ask, voices: this.voices() });
			else if (data.at !== undefined) { if (this.M) this.timeline.add(data.at, data.calls); }
			else if (this.M) this.run(data.calls);
			else this.waiting.push(data.calls);
		};
	}
	async start(bytes, tgs) {
		const M = await createEngine({
			instantiateWasm: (imports, done) => {
				// (a failure is not passed on by createEngine, which would wait for ever)
				WebAssembly.instantiate(bytes, imports).then(r => done(r.instance, r.module))
					.catch(e => this.port.postMessage({ error: `the engine did not start: ${e.message}` }));
				return {};
			},
		});
		if (!M._ed_init(sampleRate, tgs, 16, 0)) {
			this.port.postMessage({ error: 'the engine did not start' });
			return;
		}
		this.prepare = createPrepare(caller(M), { tell: (t, state) => this.port.postMessage({ prepared: [t, state] }),
			need: name => this.port.postMessage({ need: name }), now: this.now });
		this.call = this.prepare.call;
		this.tgs = tgs;
		this.M = M;
		for (const calls of this.waiting) this.run(calls);
		this.waiting = [];
		this.port.postMessage({ started: sampleRate });
	}
	run(calls) {
		for (const c of calls) this.call(...c);
	}
	voices() {
		if (!this.M) return [];
		return Array.from({ length: this.tgs }, (_, t) => this.M._ed_voice_count(t));
	}
	wake() {
		this.quiet = 0;
		this.asleep = false;
	}
	process(inputs, outputs) {
		const from = this.now(), going = this.work(outputs[0]);
		this.spent += this.now() - from;
		if (++this.quanta * outputs[0][0]?.length >= Window * sampleRate) {
			const part = this.spent / (1000 * Window);
			this.spent = this.quanta = 0;
			if (this.late ? part < Fine : part > Much) this.port.postMessage({ late: this.late = !this.late });
		}
		return going;
	}
	work(out) {
		if (!this.M || out.length < 2) return true;
		if (this.asleep) {
			if (!this.timeline.length) return true;	// (the outputs are silence)
			this.wake();
		}
		this.timeline.due(currentTime + out[0].length / sampleRate);
		this.prepare.tick(PrepareMs);
		const p = this.M._ed_render() >> 2, H = this.M.HEAPF32;
		const L = out[0], R = out[1];
		let peak = 0;
		for (let i = 0; i < L.length; i++) {
			const l = H[p + 2 * i], r = H[p + 2 * i + 1];
			L[i] = l;
			R[i] = r;
			peak = Math.max(peak, Math.abs(l), Math.abs(r));
		}
		if (peak >= Quiet || this.timeline.length || this.prepare.busy) this.quiet = 0;
		else if (++this.quiet * L.length >= QuietSeconds * sampleRate) {
			if (this.voices().every(n => n === 0)) {
				this.asleep = true;
				this.port.postMessage({ idle: this.heard });
			} else this.quiet = 0;
		}
		return true;
	}
}

registerProcessor('minidexed', Engine);
