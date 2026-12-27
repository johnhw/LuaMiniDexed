// prepare.js: what a voice only names, and that takes long to have ready (a wave that is made, a font), got ready
// beside an engine: what the Pi does with it in prepare.lua and synthcore.lua. It runs where its engine does (the
// worklet, which gives it a little of each quantum; the measure of loudness, which waits for it). How each is made
// the synth core says: natives of its own by name (src/cores/NAME/editor/code.js, described.js).
//
//   const P = createPrepare(call, { tell, need, now })    call: enginecall.js's
//     P.call(name, ...args)    a call to the engine, passed on; and these of its own:
//        'prepare', t, values, wants     TG t's voice, all its parameters, once what it wants is ready. The TG plays on
//                 with the voice it had; if that was another synth's, with this one, and 0 for what is not ready.
//                 wants: [{ at: the parameter that is given its number, key: what it is known by, open: [native, ...args],
//                 step, close, error: natives' names, keep: ms, file }]. One key is one thing, which the TGs share.
//                 file: one of site/cores/ that is to be here first, for the natives to open by its name
//     P.file(name, bytes, why)    that file, asked for by need(name); bytes null: it did not come, and why
//     P.tick(ms)               a step of what there is to do, for about ms
//     P.finish()               all of it, now
//     P.busy                   there is something to do
//     tell(t, state)           TG t's wants: { state: 'making', done: 0 to 1 }, 'ready' or 'failed' (why); loads: true, if
//                              there is a file to it
//   coreFile(name)             the page's need: a file of site/cores/, fetched (a promise of its bytes)

const Settle = 100;		// ms a key stays wanted before it is begun: a slider goes past many
const Most = 16;		// steps at a time, where the clock is too coarse to tell
const TellEvery = 100;		// ms

export async function coreFile(name) {
	const r = await fetch(new URL(`../cores/${name}`, import.meta.url));
	if (!r.ok) throw new Error(`${name}: ${r.status}`);
	return new Uint8Array(await r.arrayBuffer());
}

export function createPrepare(call, { tell = () => {}, need = () => {}, now = () => Date.now() } = {}) {
	const items = new Map();	// key -> { how: a want, state: 'waiting' | 'making' | 'ready' | 'failed', n, since, done, why }
	const voices = new Map();	// t -> { values, wants, waits }
	const fresh = new Set();	// the TGs that have been given another synth, and no voice yet
	const files = new Map();	// name -> whether it is here (else it is on its way)
	let making = null, told = 0;

	const wanted = key => [...voices.values()].some(v => v.wants.some(w => w.key === key));
	const load = (t, v) => call('ed_voice_params', t, v.values, v.values.length);
	const states = (t, v) => {
		const its = v.wants.map(w => items.get(w.key)), failed = its.find(i => i.state === 'failed');
		const left = its.filter(i => i.state === 'waiting' || i.state === 'making');
		const loads = v.wants.some(w => w.file);
		tell(t, left.length ? { state: 'making', loads, done: 1 - left.reduce((a, i) => a + 1 - i.done, 0) / its.length }
			: failed ? { state: 'failed', loads, why: failed.why } : { state: 'ready' });
	};
	// TG t's voice, if all that it wants is ready, or cannot be had
	function settle(t) {
		const v = voices.get(t);
		if (!v?.waits) return;
		let ready = true;
		for (const w of v.wants) {
			const it = items.get(w.key);
			v.values[w.at] = it.state === 'ready' ? it.n : 0;
			if (it.state === 'waiting' || it.state === 'making') ready = false;
		}
		const first = fresh.delete(t);
		if (ready || first) load(t, v);
		if (ready) v.waits = false;
	}
	function leave(t) {
		for (const w of voices.get(t)?.wants ?? []) if (items.has(w.key)) items.get(w.key).since = now();	// (from now nobody may want it)
		voices.delete(t);
	}
	function prepare(t, values, wants) {
		const before = voices.get(t)?.wants ?? [];
		leave(t);
		for (const w of wants) {
			const it = items.get(w.key);
			// (one that failed is tried again when it is asked for anew)
			if (!it || (it.state === 'failed' && !before.some(b => b.key === w.key))) items.set(w.key, { how: w, state: 'waiting', since: now(), done: 0 });
		}
		const v = { values, wants, waits: true };
		voices.set(t, v);
		settle(t);
		if (wants.length) states(t, v);
	}
	const why = it => call.text(it.how.error);
	function ended(it, state, reason) {
		Object.assign(it, { state, since: now(), why: reason });
		if (making === it) making = null;
		for (const [t, v] of voices) if (v.wants.some(w => items.get(w.key) === it)) { settle(t); states(t, v); }
	}
	// One that nobody wants given back: true if there was one that could be
	function drop(age) {
		for (const [key, it] of items) {
			if (it.state === 'failed' && !wanted(key)) items.delete(key);
			else if (it.state === 'ready' && !wanted(key) && now() - it.since >= (age ?? it.how.keep) && call(it.how.close, it.n)) {
				items.delete(key);
				return true;
			}
		}
		return false;
	}
	const NoMemory = -2;
	function file(name, bytes, reason) {
		if (bytes) {
			call.file(name, bytes);
			files.set(name, true);
			return;
		}
		files.delete(name);			// (asked for again when it is wanted anew)
		for (const it of items.values()) if (it.how.file === name && it.state === 'waiting') ended(it, 'failed', reason);
	}
	// One step: false if there is nothing to do yet
	function step(settled) {
		if (making && !wanted(making.how.key)) {	// (passed over: another is wanted by now)
			call(making.how.close, making.n);
			items.delete(making.how.key);
			making = null;
			return true;
		}
		if (making) {
			const it = making, done = call(it.how.step, it.n, 0);
			if (done >= 1) ended(it, 'ready');
			else if (done >= 0) it.done = done;
			else {
				const text = why(it);
				call(it.how.close, it.n);
				if (done === NoMemory && drop(0)) Object.assign(it, { state: 'waiting', done: 0 }), making = null;	// (again, with what that gave back)
				else ended(it, 'failed', text);
			}
			return true;
		}
		for (const [key, it] of items) {
			if (it.state !== 'waiting') continue;
			if (!wanted(key)) { items.delete(key); continue; }
			if (!settled && now() - it.since < Settle) continue;
			const from = it.how.file;
			if (from && !files.has(from)) { files.set(from, false); need(from); }
			if (from && !files.get(from)) {
				if (settled && it.state === 'waiting') file(from, null, `${from} is not here`);
				continue;
			}
			const n = call(...it.how.open);
			if (n > 0) making = Object.assign(it, { n, state: 'making' });
			else if (!(n === NoMemory && drop(0))) ended(it, 'failed', why(it));
			return true;
		}
		return drop();
	}

	const P = {
		call(name, ...args) {
			const t = args[0], v = voices.get(t);
			if (name === 'prepare') return prepare(...args);
			if (name === 'ed_tg_core') { leave(t); fresh.add(t); }
			else if (name === 'ed_voice_params') { leave(t); fresh.delete(t); }
			else if (name === 'ed_voice_param' && v) {
				v.values[args[1]] = args[2];
				if (v.waits) return undefined;		// (it comes with the rest)
			}
			return call(name, ...args);
		},
		tick(ms) {
			const from = now();
			for (let i = 0; i < Most && now() - from < ms; i++) if (!step(false)) break;
			if (!making || from - told < TellEvery) return;
			told = from;
			for (const [t, v] of voices) if (v.waits) states(t, v);
		},
		file,
		finish() { while ([...voices.values()].some(v => v.waits)) step(true); },
		get busy() { return !!making || [...items.values()].some(i => i.state === 'waiting'); },
	};
	return P;
}
