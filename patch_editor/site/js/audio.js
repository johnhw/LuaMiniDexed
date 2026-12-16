// audio.js: the sound, started: an AudioContext with the engine in an
// AudioWorklet (worklet.js). The wasm bytes are fetched here and passed to
// the worklet, which instantiates them, so no cross-origin isolation is
// needed. Calls are sent in batches: those made together, at once.
//
//   const a = startAudio({ tgs })
//   a.call(name, ...args)    a call to the engine (worklet.js's arguments)
//   a.resume()               after a gesture (a browser starts an
//                            AudioContext suspended until one)
//   a.context                the AudioContext
//   a.node                   the worklet's node (null until started)
//   a.started                a promise: the sample rate, once playing

export function startAudio({ tgs }) {
	const context = new AudioContext({ latencyHint: 'interactive' });
	let node = null, batch = [], queued = false;
	const flush = () => {
		queued = false;
		if (node && batch.length) { node.port.postMessage({ calls: batch }); batch = []; }
	};
	const started = (async () => {
		const [, bytes] = await Promise.all([
			context.audioWorklet.addModule(new URL('./worklet.js', import.meta.url)),
			fetch(new URL('../engine.wasm', import.meta.url)).then(r => r.arrayBuffer()),
		]);
		node = new AudioWorkletNode(context, 'minidexed', { numberOfInputs: 0, outputChannelCount: [2] });
		const rate = new Promise((resolve, reject) => {
			node.port.onmessage = ({ data }) => (data.error ? reject(new Error(data.error)) : resolve(data.started));
		});
		node.port.postMessage({ wasm: bytes, tgs }, [bytes]);
		node.connect(context.destination);
		flush();
		return rate;
	})();
	function call(...args) {
		batch.push(args);
		if (!queued) { queued = true; queueMicrotask(flush); }
	}
	return { call, context, started, get node() { return node; }, resume: () => context.state !== 'running' && context.resume() };
}
