// util.js: the small helpers the editor's modules share. A path is keys
// joined by dots ("tg.0.voice_data.ops.3.level"); a table is an object or
// a list (Lua's table, as a JSON file has it).

export const isObject = v => v !== null && typeof v === 'object' && !Array.isArray(v);
export const isTable = v => v !== null && typeof v === 'object';
export const given = v => v !== undefined && v !== null;
export const plain = v => JSON.parse(JSON.stringify(v));	// a copy, undefined left out
export const whole = v => Math.floor((Number(v) || 0) + 0.5);	// (not a number: 0)
export const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));

// the value at path, or undefined (making nothing on the way)
export const at = (o, path) => path.split('.').reduce((v, k) => (isTable(v) ? v[k] : undefined), o);

// sets the value at path, making an object for each key on the way that
// has no table
export function put(o, path, value) {
	const keys = path.split('.');
	for (const k of keys.slice(0, -1)) o = isTable(o[k]) ? o[k] : (o[k] = {});
	o[keys.at(-1)] = value;
}
