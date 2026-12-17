// worklet.js: the engine that plays, in an AudioWorklet (audio.js starts
// it). The page sends the engine's wasm bytes once ({ wasm, tgs }), then
// batches of calls ({ calls: [[name, ...args], ...] }), taken between
// chunks in the order sent; calls that come before the engine has started
// wait for it. A batch with a time ({ calls, at }: the AudioContext's
// seconds) waits for the quantum it falls in (timeline.js); { cancel: true }
// drops those waiting (running their note offs and controllers). { ask,
// voices: true } is answered with { answer: ask, voices: [the notes each
// TG has sounding] }. An argument is a number, a typed array (copied into the
// engine's memory, its address passed) or null (0). Each 128-frame quantum
// is one ed_render.

import createEngine from '../engine.mjs';
import { createTimeline } from './timeline.js';

const Arena = 64 * 1024;		// bytes, for a call's arrays

class Engine extends AudioWorkletProcessor {
	constructor() {
		super();
		this.M = null;
		this.waiting = [];
		this.timeline = createTimeline(calls => this.run(calls));
		this.port.onmessage = ({ data }) => {
			if (data.wasm) this.start(data.wasm, data.tgs);
			else if (data.cancel) { if (this.M) this.timeline.cancel(); }
			else if (data.ask !== undefined) this.port.postMessage({ answer: data.ask, voices: this.voices() });
			else if (data.at !== undefined) { if (this.M) this.timeline.add(data.at, data.calls); }
			else if (this.M) this.run(data.calls);
			else this.waiting.push(data.calls);
		};
	}
	async start(bytes, tgs) {
		const M = await createEngine({
			instantiateWasm(imports, done) {
				WebAssembly.instantiate(bytes, imports).then(r => done(r.instance, r.module));
				return {};
			},
		});
		if (!M._ed_init(sampleRate, tgs, 16, 0)) {
			this.port.postMessage({ error: 'the engine did not start' });
			return;
		}
		this.arena = M._malloc(Arena);
		this.tgs = tgs;
		this.M = M;
		for (const calls of this.waiting) this.run(calls);
		this.waiting = [];
		this.port.postMessage({ started: sampleRate });
	}
	run(calls) {
		const M = this.M;
		for (const [name, ...args] of calls) {
			let at = this.arena;
			const values = args.map(a => {
				if (a === null) return 0;
				if (!ArrayBuffer.isView(a)) return a;
				const bytes = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
				if (at + bytes.length > this.arena + Arena) return 0;
				M.HEAPU8.set(bytes, at);
				const p = at;
				at += (bytes.length + 7) & ~7;
				return p;
			});
			M[`_${name}`](...values);
		}
	}
	voices() {
		if (!this.M) return [];
		return Array.from({ length: this.tgs }, (_, t) => this.M._ed_voice_count(t));
	}
	process(inputs, outputs) {
		const out = outputs[0];
		if (!this.M || out.length < 2) return true;
		this.timeline.due(currentTime + out[0].length / sampleRate);
		const p = this.M._ed_render() >> 2, H = this.M.HEAPF32;
		const L = out[0], R = out[1];
		for (let i = 0; i < L.length; i++) {
			L[i] = H[p + 2 * i];
			R[i] = H[p + 2 * i + 1];
		}
		return true;
	}
}

registerProcessor('minidexed', Engine);
