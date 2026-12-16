// Speed of the browser build: renders TGs playing every voice they have
// through every effect, and reports how many times faster than real time.
// node patch_editor/wasm/bench.mjs [ENGINE 0-2] [VOICES PER TG]
import createEngine from './out/engine.mjs';
import { readFileSync } from 'node:fs';

const engineType = +(process.argv[2] ?? 0);	// 0 msfa, 1 mki, 2 opl
const voices = +(process.argv[3] ?? 16);
const rate = 48000, seconds = 10;
const rom = [...readFileSync(new URL('../../src/lua/voices_rom.lua', import.meta.url), 'utf8')
	.matchAll(/"([0-9A-F]{312})"/g)].map(m => Uint8Array.from(m[1].match(/../g), h => parseInt(h, 16)));

async function run(tgs) {
	const M = await createEngine();
	M._md_init(rate, tgs, engineType);
	const buf = M._malloc(156);
	for (let tg = 0; tg < tgs; tg++) {
		M.HEAPU8.set(rom[tg % rom.length], buf);
		M._md_load_voice(tg, buf);
		M._md_voices(tg, voices);
	}
	for (const [fx, on] of [[0, 1], [2, 1], [3, 1], [4, 1]]) {
		const name = M.stringToNewUTF8('enabled');
		M._md_fx_set(fx, name, on);
	}
	for (let tg = 0; tg < tgs; tg++) { M._md_send(1, tg, 0.5); M._md_send(2, tg, 0.3); }
	const chunks = Math.round(seconds * rate / M._md_chunk_frames());
	let peak = 0;
	const t0 = performance.now();
	for (let c = 0; c < chunks; c++) {
		if (c % 375 === 0) {		// every second: all the voices, a new chord
			for (let tg = 0; tg < tgs; tg++)
				for (let v = 0; v < voices; v++) {
					M._md_keyup(tg, 36 + ((c / 375 + 1) % 2) * 3 + v * 3);
					M._md_keydown(tg, 36 + ((c / 375) % 2) * 3 + v * 3, 100);
				}
		}
		const p = M._md_render() >> 2;
		for (let i = 0; i < 256; i += 32) peak = Math.max(peak, Math.abs(M.HEAPF32[p + i]));
	}
	const ms = performance.now() - t0;
	return { tgs, x: seconds * 1000 / ms, peak };
}

for (const tgs of [1, 4, 8, 16]) {
	const r = await run(tgs);
	console.log(`engine ${engineType}, ${r.tgs} TGs x ${voices} voices, all effects: ` +
		    `${r.x.toFixed(1)}x real time (peak ${r.peak.toFixed(2)})`);
}
