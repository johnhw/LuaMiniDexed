// worklet.js: the engine that plays, in an AudioWorklet (audio.js starts
// it). The page sends the engine's wasm bytes once ({ wasm, tgs }), then
// batches of calls ({ calls: [[name, ...args], ...] }), taken between
// chunks in the order sent; calls that come before the engine has started
// wait for it. An argument is a number, a typed array (copied into the
// engine's memory, its address passed) or null (0). Each 128-frame quantum
// is one ed_render.

import createEngine from '../engine.mjs';

const Arena = 64 * 1024;		// bytes, for a call's arrays

class Engine extends AudioWorkletProcessor {
	constructor() {
		super();
		this.M = null;
		this.waiting = [];
		this.port.onmessage = ({ data }) => {
			if (data.wasm) this.start(data.wasm, data.tgs);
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
	process(inputs, outputs) {
		const out = outputs[0];
		if (!this.M || out.length < 2) return true;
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
