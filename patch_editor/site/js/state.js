// The edit's one state object, and the only way it changes: set(path,
// value). Each change is recorded for undo; the changes between begin()
// and end() (a drag, an import) are one step. Undo and redo put the values
// back through the same path, so whatever shows a value hears of it. While
// a step is open they do nothing, and return null (its changes are not yet
// a step to take back).
//
// A path is the keys from the root, joined by dots: "tg.0.voice_data.ops.3.level".
//
//   const s = createState(root)          { flat: true }: a path is one key
//                          of root, dots and all ("tg1.voice", "tg1.voice.lfo.speed")
//   s.get(path)            s.set(path, value)
//   s.put(path, value)     set from elsewhere (the Pi): heard, but no step
//   s.begin(label) ... s.end()     s.open(): in between
//   s.undo()  s.redo()     s.canUndo()  s.canRedo()
//   s.forget()             nothing to undo or redo any more
//   s.watch(path, fn)      fn(value, path) after each change of path;
//                          watch('*', fn) hears every change
//                          (both return a function that stops the watching)
//
//   scope(state)           the state for a control that may be taken away: get, set, begin, end and
//                          watch, and stop(), which ends its watches and a step it has open (a drag's);
//                          it sets nothing after. also(stop): what else to call then

import { at, put as putAt } from './util.js';

const Limit = 1000;			// undo steps kept

export function scope(state) {
	const watches = [];
	let steps = 0, stopped = false;
	const end = () => { if (steps > 0) { steps--; state.end(); } };
	return {
		get: state.get, end,
		also: stop => { watches.push(stop); },
		set: (path, value) => { if (!stopped) state.set(path, value); },
		begin: label => { if (!stopped) { steps++; state.begin(label); } },
		watch(path, fn) {
			const stop = state.watch(path, fn);
			watches.push(stop);
			return stop;
		},
		stop() {
			stopped = true;
			for (const s of watches.splice(0)) s();
			while (steps) end();
		},
	};
}

export function createState(root, { limit = Limit, flat = false } = {}) {
	const undos = [], redos = [];
	const watchers = new Map();
	let group = null, depth = 0;	// group: { label, changes, by: path -> its change }

	const get = path => (flat ? root[path] : at(root, path));	// (making nothing on the way)
	function tell(path, value) {
		for (const fn of watchers.get(path) ?? []) fn(value, path);
		for (const fn of watchers.get('*') ?? []) fn(value, path);
	}
	function put(path, value) {
		if (flat) root[path] = value; else putAt(root, path, value);
		tell(path, value);
	}
	function record(step) {
		undos.push(step);
		if (undos.length > limit) undos.shift();
		redos.length = 0;
		tell('#history', null);
	}

	function set(path, value) {
		const old = get(path);
		if (Object.is(old, value)) return;
		put(path, value);
		if (group) {
			// within a gesture, a path's first old value and its last new one
			const c = group.by.get(path);
			if (c) c.value = value;
			else {
				const n = { path, old, value };
				group.changes.push(n);
				group.by.set(path, n);
			}
		} else {
			record({ label: path, changes: [{ path, old, value }] });
		}
	}
	function begin(label = '') {
		if (depth++ === 0) group = { label, changes: [], by: new Map() };
	}
	function end() {
		if (depth === 0 || --depth > 0) return;
		const { label, changes } = group;
		group = null;
		const step = { label, changes: changes.filter(c => !Object.is(c.old, c.value)) };
		if (step.changes.length) record(step);
	}
	function undo() {
		const step = group ? null : undos.pop();
		if (!step) return null;
		for (const c of [...step.changes].reverse()) put(c.path, c.old);
		redos.push(step);
		tell('#history', null);
		return step;
	}
	function redo() {
		const step = group ? null : redos.pop();
		if (!step) return null;
		for (const c of step.changes) put(c.path, c.value);
		undos.push(step);
		tell('#history', null);
		return step;
	}
	function watch(path, fn) {
		if (!watchers.has(path)) watchers.set(path, new Set());
		watchers.get(path).add(fn);
		return () => watchers.get(path).delete(fn);
	}

	function forget() {
		undos.length = redos.length = 0;
		tell('#history', null);
	}

	return {
		root, get, set, put, forget, begin, end, undo, redo, watch,
		open: () => depth > 0,
		canUndo: () => undos.length > 0,
		canRedo: () => redos.length > 0,
		history: () => undos,		// the steps undo takes, oldest first
		future: () => redos,		// those redo takes, the next last
	};
}
