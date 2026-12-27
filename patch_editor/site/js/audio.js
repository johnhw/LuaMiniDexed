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
//   a.on                     whether the sound is on: running, or asleep
//                            (below); a.setOn(on) turns it on or off (the
//                            Sound button), a.onChange(fn) is told
//   a.wake()                 asleep: the context resumed (a promise)
//   a.onLate(fn)             fn(late): the sound is more than this browser can play in time, or no more (worklet.js)
//   a.onPrepared(fn)         fn(t, state): how far it is with what TG t's voice only names (prepare.js)
//   a.keepAwake(fn)          never asleep while fn() is true (a MIDI file
//                            playing: the context's clock must run)
//
// Asleep: when the worklet has been silent a while it stops running the
// engine and says so; SleepAfter ms later, if nothing has come since, the
// context is suspended too, which stops the audio thread altogether (an
// open editor then costs next to nothing). The next call, or a key or click
// in the page, resumes it. The sound stays "on" all the while.

import { coreFile } from './prepare.js';

const SleepAfter = 5000;

export function startAudio({ tgs }) {
	const context = new AudioContext({ latencyHint: 'interactive' });
	let node = null, batch = [], queued = false;
	let off = false, asleep = false, sleepTimer = null, busy = () => false;
	let resting = false;		// the worklet asleep (it said so; no call since)
	const told = new Set(), prepared = new Set(), late = new Set();
	const tell = () => { for (const fn of told) fn(); };
	const sleep = () => {
		sleepTimer = null;
		if (!resting || off || busy() || context.state !== 'running') return;
		asleep = true;
		context.suspend();
	};
	// the countdown to suspending, while the worklet rests
	const countdown = () => {
		clearTimeout(sleepTimer);
		sleepTimer = resting ? setTimeout(sleep, SleepAfter) : null;
	};
	// suspended: resumed (a key, a click: the worklet may rest on, so the
	// countdown starts again; a call stops it)
	const wake = () => {
		if (!asleep) return Promise.resolve();
		asleep = false;
		countdown();
		return off ? Promise.resolve() : context.resume();
	};
	context.addEventListener('statechange', tell);
	let stamp = null, timed = [];		// [{ at, calls }], made by at()
	const asked = new Map();
	let asks = 0, posted = 0;		// (posted: the messages with calls)
	const flush = () => {
		queued = false;
		if (!node) return;
		if (batch.length) timed.unshift({ calls: batch });
		for (const t of timed) node.port.postMessage(t);
		posted += timed.length;
		batch = [];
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
				// (idle: the messages it had had. Fewer than were sent: it
				// had not heard of the last, and wakes for it)
				if (data.idle !== undefined) { if (data.idle === posted && !queued) { resting = true; countdown(); } }
				else if (data.answer !== undefined) { asked.get(data.answer)?.(data.voices); asked.delete(data.answer); }
				else if (data.prepared) for (const fn of prepared) fn(...data.prepared);
				else if (data.need) coreFile(data.need).then(bytes => node.port.postMessage({ file: data.need, bytes }, [bytes.buffer]),
					e => node.port.postMessage({ file: data.need, bytes: null, why: e.message }));
				else if (data.late !== undefined) for (const fn of late) fn(data.late);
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
		resting = false;		// (the worklet wakes for it)
		countdown();
		wake();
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
		wake();
		const ask = ++asks;
		return new Promise(resolve => { asked.set(ask, resolve); node.port.postMessage({ ask, voices: true }); });
	}
	function setOn(on) {
		off = !on;
		asleep = false;
		countdown();
		if (on) context.resume(); else context.suspend();
		tell();
	}
	return {
		call, at, cancel, voices, context, started, wake, setOn,
		get node() { return node; },
		get on() { return context.state === 'running' || (asleep && !off); },
		onChange: fn => told.add(fn),
		onPrepared: fn => prepared.add(fn),
		onLate: fn => late.add(fn),
		keepAwake: fn => { busy = fn; },
		resume: () => { off = false; asleep = false; return context.state !== 'running' && context.resume(); },
	};
}
