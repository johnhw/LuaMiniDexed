// Speed of the browser build: TGs playing every voice they have through
// every effect; how many times faster than real time.
// node patch_editor/tests/bench.mjs [ENGINE 0-2] [VOICES PER TG] [SYNTH, a described one by its name: its factory voices]
import { readFileSync } from 'node:fs';
import { engine, ROM } from './engine-api.mjs';
import { completeSchema } from '../site/js/schema.js';
import { createCores } from '../site/js/core/core.js';
import { caller } from '../site/js/enginecall.js';
import { createPrepare } from '../site/js/prepare.js';

const type = +(process.argv[2] ?? 0);		// 0 msfa, 1 mki, 2 opl
const voices = +(process.argv[3] ?? 16);
const synth = process.argv[4];
const rate = 48000, seconds = 10;

async function run(tgs) {
	const E = await engine(rate, tgs, voices, type);
	const P = E.tgParams();
	const read = f => JSON.parse(readFileSync(new URL(`../site/${f}`, import.meta.url), 'utf8'));
	const d = synth && read(`cores/${synth}.json`);
	const core = d && createCores(completeSchema(read('schema.json'), E.M), E.M, [{ ...d, module: d.code && await import(`../site/cores/${synth}.js`) }]).of({ synth });
	const prepare = createPrepare(caller(E.M));
	for (let tg = 0; tg < tgs; tg++) {
		if (core) {
			const { voices: list } = core.banks[0], voice = list[tg % list.length];
			prepare.call('ed_tg_core', tg, core.number);
			prepare.call('prepare', tg, Float32Array.from(core.values(voice)), core.wants(voice));
			prepare.finish();
		} else E.loadVoice(tg, ROM[tg % ROM.length]);
		E.M._ed_tg_param(tg, P.reverb_send.id, 50);
		E.M._ed_tg_param(tg, P.delay_send.id, 30);
	}
	for (const e of E.effects()) {
		const p = e.params.findIndex(q => q.name === 'enabled');
		if (p >= 0) E.M._ed_fx_set(e.id, p, 1);
	}
	const chunks = Math.round(seconds * rate / E.chunk), second = Math.round(rate / E.chunk);
	const t0 = performance.now();
	for (let c = 0; c < chunks; c++) {
		if (c % second === 0) {		// every second: a new chord, every voice
			const k = c / second;
			for (let tg = 0; tg < tgs; tg++)
				for (let v = 0; v < voices; v++) {
					E.M._ed_keyup(tg, 36 + ((k + 1) % 2) * 3 + v * 3);
					E.M._ed_keydown(tg, 36 + (k % 2) * 3 + v * 3, 100);
				}
		}
		E.render();
	}
	return seconds * 1000 / (performance.now() - t0);
}

for (const tgs of [1, 4, 8, 16]) {
	const x = await run(tgs);
	console.log(`${synth ?? `engine ${type}`}, ${tgs} TGs x ${voices} voices, every effect: ${x.toFixed(1)}x real time`);
}
