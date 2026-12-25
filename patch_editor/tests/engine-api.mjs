// The engine's C API (wasm/engine.cpp) as JavaScript sees it: a little
// wrapper (strings, memory), shared by the tests and the bench.
import createEngine from '../site/engine.mjs';
import { readFileSync } from 'node:fs';

export const ROM = [...readFileSync(new URL('../../src/cores/dexed/lua/voices_rom.lua', import.meta.url), 'utf8')
	.matchAll(/"([0-9A-F]{312})"/g)].map(m => Uint8Array.from(m[1].match(/../g), h => parseInt(h, 16)));

export async function engine(rate = 48000, tgs = 8, polyphony = 16, type = 0) {
	const M = await createEngine();
	if (!M._ed_init(rate, tgs, polyphony, type)) throw new Error('ed_init');
	const str = p => (p ? M.UTF8ToString(p) : null);
	const scratch = M._malloc(4096);
	const E = {
		M, chunk: M._ed_chunk_frames(), tgs: M._ed_tg_count(),
		render() { const p = M._ed_render() >> 2; return M.HEAPF32.subarray(p, p + 2 * E.chunk); },
		bytes(data) { M.HEAPU8.set(data, scratch); return scratch; },
		floats(data, at = 2048) { M.HEAPF32.set(data, (scratch + at) >> 2); return scratch + at; },
		loadVoice(tg, voice) { M._ed_load_voice(tg, E.bytes(voice)); },
		tgParams() {
			const out = {};
			for (let i = 0; i < M._ed_tg_param_count(); i++)
				out[str(M._ed_tg_param_name(i))] = { id: i, min: M._ed_tg_param_min(i),
					max: M._ed_tg_param_max(i), default: M._ed_tg_param_default(i) };
			return out;
		},
		effects() {
			const out = [];
			for (let e = 0; e < M._ed_fx_count(); e++) {
				const params = [];
				for (let p = 0; p < M._ed_fx_param_count(e); p++)
					params.push({ name: str(M._ed_fx_param_name(e, p)), min: M._ed_fx_param_min(e, p),
						max: M._ed_fx_param_max(e, p), default: M._ed_fx_param_default(e, p),
						step: M._ed_fx_param_step(e, p), unit: str(M._ed_fx_param_unit(e, p)),
						choices: str(M._ed_fx_param_choices(e, p)), flags: M._ed_fx_param_flags(e, p) });
				out.push({ id: e, name: str(M._ed_fx_name(e)), section: str(M._ed_fx_section(e)), params });
			}
			return out;
		},
		buses() { return Array.from({ length: M._ed_bus_count() }, (_, b) => str(M._ed_bus_name(b))); },
	};
	return E;
}

// The peak of each channel over n chunks
export function peaks(E, n) {
	let l = 0, r = 0;
	for (let c = 0; c < n; c++) {
		const out = E.render();
		for (let i = 0; i < out.length; i += 2) {
			l = Math.max(l, Math.abs(out[i])); r = Math.max(r, Math.abs(out[i + 1]));
		}
	}
	return { l, r };
}
