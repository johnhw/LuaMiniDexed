// util.js: the small helpers the editor's modules share. A path is keys
// joined by dots ("tg.0.voice_data.ops.3.level"); a table is an object or
// a list (Lua's table, as a JSON file has it).

export const isObject = v => v !== null && typeof v === 'object' && !Array.isArray(v);
export const isTable = v => v !== null && typeof v === 'object';
export const given = v => v !== undefined && v !== null;
export const plain = v => JSON.parse(JSON.stringify(v));	// a copy, undefined left out
export const whole = v => Math.floor((Number(v) || 0) + 0.5);	// (not a number: 0)
export const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));

// the value at path, or undefined (making nothing on the way; a list's own functions are none)
export const at = (o, path) => path.split('.').reduce((v, k) => (isTable(v) && Object.hasOwn(v, k) ? v[k] : undefined), o);

// sets the value at path, making an object for each key on the way that
// has no table
export function put(o, path, value) {
	const keys = path.split('.');
	for (const k of keys.slice(0, -1)) o = isTable(o[k]) ? o[k] : (o[k] = {});
	o[keys.at(-1)] = value;
}

// a table's leaves: Map path -> value (undefined left out), the paths
// under prefix; into lists too, by index, unless lists is false (then a
// list is a value)
export function leaves(o, prefix = '', { lists = true } = {}) {
	const out = new Map();
	const walk = (v, p) => {
		if (isTable(v) && (lists || !Array.isArray(v)))
			for (const [k, x] of Object.entries(v)) walk(x, p ? `${p}.${k}` : k);
		else if (v !== undefined) out.set(p, v);
	};
	walk(o, prefix);
	return out;
}
export function sameLeaves(a, b) {
	if (a.size !== b.size) return false;
	for (const [k, v] of a) if (b.get(k) !== v) return false;
	return true;
}
// the same leaves
export const equal = (a, b) => sameLeaves(leaves(a), leaves(b));
// leaves(o), kept for each table o that does not change (a bank's voice)
export function leafCache() {
	const cache = new WeakMap();
	return o => {
		if (!isTable(o)) return leaves(o);
		if (!cache.has(o)) cache.set(o, leaves(o));
		return cache.get(o);
	};
}

// fn, run once for any number of calls before schedule runs it (schedule:
// queueMicrotask, requestAnimationFrame)
export function coalesce(fn, schedule) {
	let queued = false;
	return () => {
		if (queued) return;
		queued = true;
		schedule(() => { queued = false; fn(); });
	};
}

// What the browser keeps of the page's (not the edit's) under key: an
// object of defaults' fields, as kept (what is not kept, or cannot be read,
// the default's), with save() to keep it. Storage the browser blocks is no
// error: nothing is kept.
export function prefs(key, defaults) {
	let kept = null;
	try { kept = JSON.parse(localStorage.getItem(key)); } catch { /* none, or blocked */ }
	const p = { ...defaults, ...(isObject(kept) ? kept : {}) };
	Object.defineProperty(p, 'save', {
		value: () => { try { localStorage.setItem(key, JSON.stringify(p)); } catch { /* not kept */ } },
	});
	return p;
}
