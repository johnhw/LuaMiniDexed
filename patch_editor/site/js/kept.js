// kept.js: what a file has that the editor does not understand (a newer version's setting, a value
// that is not valid, a script's wave), so that a file written again has it still, as the Pi's saves do
// (src/lua/kept.lua).
//
// A list of entries, each a list of [path, raw, used]: the file had raw at path, and used plays in its
// place (null: nothing). Written, an entry's raws go back if every one of its paths still has what
// played: what was changed since is the user's, and the raws are gone. It is in the edit, as `kept` of what
// it belongs to (the performance, a TG, a voice), so it goes where that goes, and no file has it.

import { at, equal, given, isTable, put } from './util.js';

const same = (a, b) => (isTable(a) || isTable(b) ? isTable(a) && isTable(b) && equal(a, b) : a === b);

// o with its list, if there is anything in it
export const withKept = (o, kept) => (kept.length ? { ...o, kept: structuredClone(kept) } : o);

// The raws put back in o, a table to be written, which loses its list; played(path): what o has there as it plays, if
// a file leaves some of it out
export function putBack(o, kept, played = path => at(o, path)) {
	delete o.kept;
	for (const entry of Array.isArray(kept) ? kept : []) {
		if (!entry.every(([path, , used]) => same(played(path) ?? null, used ?? null))) continue;
		for (const [path, raw] of entry) if (given(raw)) put(o, path, structuredClone(raw));
	}
	return o;
}
