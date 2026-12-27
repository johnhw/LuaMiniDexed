// What of the site the tests share: the engine started (it plays nothing), and the modules on it, as editor.js has them.
//
//   read(file)               a JSON file of site/
//   M, raw, schema           the engine; schema.json, and it completed
//   descriptions             of the synths but the DX7, each with its module
//   coreBytes(name)          a file that a synth's page fetches (prepare.js)
//   cores, DX7, D            all the synths (core.js); the DX7, and its files (dx7.js)
//   F                        perffile.js's; demo(): the demo performance, an edit
//   rig(call)                an engine that plays, and a sound on it: { P, sound, prepare, log, render }. log: its calls;
//                            render(chunks): so many of them, left and right in turn

import { readFileSync } from 'node:fs';
import createEngine from '../site/engine.mjs';
import { createCores } from '../site/js/core/core.js';
import { caller } from '../site/js/enginecall.js';
import { perfFiles } from '../site/js/perffile.js';
import { createPrepare } from '../site/js/prepare.js';
import { completeSchema } from '../site/js/schema.js';
import { createSound } from '../site/js/sound.js';

const TGs = 8, Chunk = 256;
export const text = file => readFileSync(new URL(`../site/${file}`, import.meta.url), 'utf8');
export const coreBytes = name => new Uint8Array(readFileSync(new URL(`../site/cores/${name}`, import.meta.url)));
export const read = file => JSON.parse(text(file));

export const M = await createEngine();
M._ed_init(48000, TGs, 16, 0);
export const raw = read('schema.json'), schema = completeSchema(raw, M);
export const descriptions = await Promise.all(raw.cores.map(async name => {
	const d = read(`cores/${name}.json`);
	return { ...d, module: d.code && await import(`../site/cores/${name}.js`) };
}));
export const cores = createCores(schema, M, descriptions), DX7 = cores.first, D = DX7.voices;
export const F = perfFiles(schema, cores, { tgs: TGs });
export const demo = () => F.read(text('demo/performance.json'), 'performance').value;

export async function rig(tgs = TGs) {
	const P = await createEngine(), log = [], refused = [];		// (refused: the slots the engine would not build: one an operator plays)
	P._ed_init(48000, tgs, 16, 0);
	const play = caller(P);
	const call = (name, ...a) => {
		log.push([name, ...a]);
		const got = play(name, ...a);
		if (name === 'ed_wave_table' && !got) refused.push(a[0]);
		return got;
	};
	const prepare = createPrepare(Object.assign(call, { file: play.file, text: play.text }), { need: name => prepare.file(name, coreBytes(name)) });
	const sound = createSound({ schema, cores, engine: M, call: prepare.call, tgs });
	const render = chunks => {
		const out = new Float32Array(Chunk * chunks);
		for (let c = 0; c < chunks; c++) { const p = P._ed_render() >> 2; out.set(P.HEAPF32.subarray(p, p + Chunk), Chunk * c); }
		return out;
	};
	return { P, sound, prepare, log, refused, render, calls: name => log.filter(c => c[0] === name) };
}
export const loudest = x => x.reduce((m, v) => Math.max(m, Math.abs(v)), 0);
