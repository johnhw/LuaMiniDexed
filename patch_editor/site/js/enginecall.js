// enginecall.js: the engine's C functions called with JavaScript's values, for the worklet
// (worklet.js), the measure of loudness (loudness.js) and the tests.
//
//   const call = caller(M)       M: the wasm module (engine.mjs)
//   call('ed_name', ...args)     what M._ed_name gives; an argument is a number, a typed array (copied into
//                                the engine's memory, its address passed; what does not fit: 0), a text (the same,
//                                as C has it) or null (0)
//   call.text('ed_name', ...args)   the same of one that gives a text
//   call.file(name, bytes)       a file for the synths' natives to read, of any size: it stays in the engine's memory

const Arena = 64 * 1024;		// bytes, for a call's arrays

export function caller(M) {
	const arena = M._malloc(Arena);
	const call = (name, ...args) => {
		let at = arena;
		return M[`_${name}`](...args.map(a => {
			if (a === null) return 0;
			if (typeof a === 'string') a = Uint8Array.from(unescape(encodeURIComponent(`${a}\0`)), c => c.charCodeAt());	// (a worklet has no TextEncoder)
			if (!ArrayBuffer.isView(a)) return a;
			const bytes = new Uint8Array(a.buffer, a.byteOffset, a.byteLength);
			if (at + bytes.length > arena + Arena) return 0;
			const p = at;
			M.HEAPU8.set(bytes, p);
			at += (bytes.length + 7) & ~7;
			return p;
		}));
	};
	call.text = (...args) => M.UTF8ToString(call(...args));
	call.file = (name, bytes) => {
		const p = M._malloc(bytes.length);
		M.HEAPU8.set(bytes, p);
		call('ed_file', name, p, bytes.length);
	};
	return call;
}
