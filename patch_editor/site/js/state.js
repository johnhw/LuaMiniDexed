// The edit's one state object, and the only way it changes: set(path,
// value). Each change is recorded for undo; the changes between begin()
// and end() (a drag, an import) are one step. Undo and redo put the values
// back through the same path, so whatever shows a value hears of it.
//
// A path is the keys from the root, joined by dots: "tg.0.voice_data.ops.3.level".
//
//   const s = createState(root)
//   s.get(path)            s.set(path, value)
//   s.begin(label) ... s.end()
//   s.undo()  s.redo()     s.canUndo()  s.canRedo()
//   s.watch(path, fn)      fn(value, path) after each change of path;
//                          watch('*', fn) hears every change
//                          (both return a function that stops the watching)

const Limit = 1000;			// undo steps kept

export function createState(root, { limit = Limit } = {}) {
	const undos = [], redos = [];
	const watchers = new Map();
	let group = null, depth = 0;

	function locate(path) {
		const keys = path.split('.');
		let o = root;
		for (let k = 0; k < keys.length - 1; k++) {
			if (o[keys[k]] === undefined) o[keys[k]] = {};
			o = o[keys[k]];
		}
		return [o, keys[keys.length - 1]];
	}
	function get(path) {		// (making nothing on the way)
		let o = root;
		for (const k of path.split('.')) {
			if (o === null || typeof o !== 'object') return undefined;
			o = o[k];
		}
		return o;
	}
	function tell(path, value) {
		for (const fn of watchers.get(path) ?? []) fn(value, path);
		for (const fn of watchers.get('*') ?? []) fn(value, path);
	}
	function put(path, value) {
		const [o, k] = locate(path);
		o[k] = value;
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
			const c = group.changes.find(c => c.path === path);
			if (c) c.value = value;
			else group.changes.push({ path, old, value });
		} else {
			record({ label: path, changes: [{ path, old, value }] });
		}
	}
	function begin(label = '') {
		if (depth++ === 0) group = { label, changes: [] };
	}
	function end() {
		if (depth === 0 || --depth > 0) return;
		const g = group;
		group = null;
		g.changes = g.changes.filter(c => !Object.is(c.old, c.value));
		if (g.changes.length) record(g);
	}
	function undo() {
		const step = undos.pop();
		if (!step) return null;
		for (const c of [...step.changes].reverse()) put(c.path, c.old);
		redos.push(step);
		tell('#history', null);
		return step;
	}
	function redo() {
		const step = redos.pop();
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

	return {
		root, get, set, begin, end, undo, redo, watch,
		canUndo: () => undos.length > 0,
		canRedo: () => redos.length > 0,
		history: () => undos,		// the steps undo takes, oldest first
		future: () => redos,		// those redo takes, the next last
	};
}
