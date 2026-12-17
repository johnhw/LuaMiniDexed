// audio.js: the sound, started: an AudioContext with the engine in an
// AudioWorklet (worklet.js). The wasm bytes are fetched here and passed to
// the worklet, which instantiates them, so no cross-origin isolation is
// needed. Calls are sent in batches: those made together, at once.
//
//   const a = startAudio({ tgs })
//   a.call(name, ...args)    a call to the engine (worklet.js's arguments)
//   a.at(time, fn)           the calls fn() makes, run at time (the
//                            context's seconds) rather than at once
//   a.cancel()               the calls waiting for their time dropped (their
//                            note offs and controllers run now)
//   a.voices()               a promise: the notes each TG has sounding
//   a.resume()               after a gesture (a browser starts an
//                            AudioContext suspended until one)
//   a.context                the AudioContext
//   a.node                   the worklet's node (null until started)
//   a.started                a promise: the sample rate, once playing

export function startAudio({ tgs }) {
	const context = new AudioContext({ latencyHint: 'interactive' });
	let node = null, batch = [], queued = false;
	let stamp = null, timed = [];		// [{ at, calls }], made by at()
	const asked = new Map();
	let asks = 0;
	const flush = () => {
		queued = false;
		if (!node) return;
		if (batch.length) { node.port.postMessage({ calls: batch }); batch = []; }
		for (const t of timed) node.port.postMessage(t);
		timed = [];
	};
	const started = (async () => {
		const [, bytes] = await Promise.all([
			context.audioWorklet.addModule(new URL('./worklet.js', import.meta.url)),
			fetch(new URL('../engine.wasm', import.meta.url)).then(r => r.arrayBuffer()),
		]);
		node = new AudioWorkletNode(context, 'minidexed', { numberOfInputs: 0, outputChannelCount: [2] });
		const rate = new Promise((resolve, reject) => {
			node.port.onmessage = ({ data }) => {
				if (data.answer !== undefined) { asked.get(data.answer)?.(data.voices); asked.delete(data.answer); }
				else if (data.error) reject(new Error(data.error));
				else resolve(data.started);
			};
		});
		node.port.postMessage({ wasm: bytes, tgs }, [bytes]);
		node.connect(context.destination);
		flush();
		return rate;
	})();
	function call(...args) {
		if (stamp === null) batch.push(args);
		else {
			const last = timed.at(-1);
			if (last?.at === stamp) last.calls.push(args);
			else timed.push({ at: stamp, calls: [args] });
		}
		if (!queued) { queued = true; queueMicrotask(flush); }
	}
	function at(time, fn) {
		stamp = time;
		try { fn(); } finally { stamp = null; }
	}
	function cancel() {
		flush();			// (what waits here goes too: its note offs run)
		node?.port.postMessage({ cancel: true });
	}
	function voices() {
		if (!node) return Promise.resolve([]);
		const ask = ++asks;
		return new Promise(resolve => { asked.set(ask, resolve); node.port.postMessage({ ask, voices: true }); });
	}
	return { call, at, cancel, voices, context, started, get node() { return node; }, resume: () => context.state !== 'running' && context.resume() };
}
