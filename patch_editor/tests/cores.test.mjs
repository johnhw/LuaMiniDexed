// The synths that the editor has by their descriptions alone (site/cores/NAME.json, js/core/described.js): each test
// goes through all there are, so a new one has them by being there (notes/editor-cores.md). Voices and files against
// golden vectors of the Pi's own Lua (vectors/cores/, tools/editor-core-vectors.lua); the wasm against the same code
// as this computer runs it (native/); a performance with several synths there and back; a TG that changes synth;
// undo and redo at random; and that nothing outside a synth's own folder names it.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync, spawnSync } from 'node:child_process';
import { readFileSync, readdirSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import createEngine from '../site/engine.mjs';
import { createCores } from '../site/js/core/core.js';
import { perfFiles } from '../site/js/perffile.js';
import { changeSynth, setTree, pasteInto } from '../site/js/library.js';
import { createState } from '../site/js/state.js';
import { bitOn, pressed } from '../site/js/ui/bits.js';
import { arrange } from '../site/js/ui/panel.js';
import { refsOf } from '../site/js/ui/shapes.js';
import { called } from '../site/js/ui/rows.js';
import { createMeter } from '../site/js/loudness.js';
import { checked } from '../site/js/saving.js';
import { at, equal, leaves, plain, put } from '../site/js/util.js';
import { DX7, F, M, coreBytes, cores, demo, descriptions, loudest, raw, read, rig, schema } from './site.mjs';

const here = f => new URL(f, import.meta.url), layout = read('layout.json');
const others = cores.list.slice(1);
const vectors = core => JSON.parse(readFileSync(here(`vectors/cores/${core.Name}.json`), 'utf8'));
const file = (kind, body) => JSON.stringify({ format: 'minidexed', kind, version: 1, ...body });
const close = (a, b) => a.length === b.length && a.every((v, i) => Math.abs(v - b[i]) <= 1e-9 * Math.max(1, Math.abs(v)));

// numbers at random, the same each run
function dice(seed) {
	return n => { seed = (Math.imul(seed, 1103515245) + 12345) & 0x7fffffff; return (seed >> 8) % n; };
}
function anyVoice(core, d, roll) {
	const v = core.initVoice();
	v.name = `V${roll(1000)}`;
	for (const c of vectors(core).paths) {
		const f = fieldOf(core, c);
		if (f.type !== 'list') put(v, c, f.type === 'bool' ? roll(2) === 1 : f.choices ? f.choices[roll(f.choices.length)]
			: f.type === 'number' ? f.min + roll(f.max - f.min + 1) : f.min + (f.max - f.min) * roll(1000) / 999);
	}
	return v;
}
// (a number that the engine has, and nothing is made of)
// (not one that what is got ready first hangs on: the voice is sent with that)
const keysWith = (core, path, v) => { const voice = core.initVoice(); put(voice, path, v); return core.wants(voice).map(w => w.key).join(); };
const slide = core => core.names.find(p => { const f = fieldOf(core, p); return f.type === 'number' && keysWith(core, p, f.min) === keysWith(core, p, f.max); });
const fieldOf = (core, path) => core.panel(layout.tg).schema.sections.voice.get(path);

// (what its page fetches when it is first played)
const files = d => Object.values(d.module?.lists ?? {}).flatMap(l => l.file ?? []);

test('every synth that the schema names is there, and none is refused', () => {
	assert.deepEqual(readdirSync(here('../site/cores')).sort(), descriptions.flatMap(d => [`${d.name}.json`, ...d.code ? [`${d.name}.js`] : [], ...files(d)]).sort());
	assert.deepEqual(readdirSync(here('vectors/cores')).sort(), raw.cores.map(n => `${n}.json`).sort());
	assert.deepEqual([cores.refused, others.map(c => c.Name)], [[], raw.cores]);
});

test('a description that is not the engine\'s is refused, with why, and its TGs are kept', () => {
	for (const d of descriptions) {
		const wrong = { ...structuredClone({ ...d, module: undefined }), module: d.module };
		wrong.groups.find(g => g.rows.length).rows[0].path = 'nothing';
		const got = createCores(schema, M, [wrong]);
		assert.equal(got.list.length, 1);
		assert.match(got.refused[0].why, /not that of this engine/);
		assert.equal(got.foreign({ synth: d.name }), d.name);
		assert.match(createCores(schema, M, [{ ...d, name: 'none' }]).refused[0].why, /no such synth/);
		// a TG that a page with the synth kept, exported by this one: its voice goes with it
		const tg = { ...demo().tg[0], synth: d.name, voice_data: cores.of({ synth: d.name }).initVoice() };
		const out = JSON.parse(perfFiles(schema, got).text('tg', tg));
		assert.deepEqual([out.synth, out.core[d.name].voice_data, 'voice_data' in out], [d.name, tg.voice_data, false]);
	}
});

test('voices: read, written and given to the engine as the Pi does', () => {
	for (const core of others) {
		const V = vectors(core);
		assert.ok(V.voices.length > 100);
		for (const c of V.voices) {
			const what = `${core.Name}: ${JSON.stringify(c.file)}`, warnings = [], kept = [];
			const v = core.readVoice(c.file, w => warnings.push(w), kept);
			assert.deepEqual(warnings.sort(), c.warnings, what);
			assert.deepEqual(V.paths.filter(p => at(v, p) === undefined), [], what);
			const values = core.values(v), theirs = core.names.map(p => c.values[p] ?? V.defaults[p]);
			assert.ok(close(values, theirs), `${what}: ${values}, ${theirs}`);
			// (a file: here alone. On the Pi it is in the kernel)
			const wants = core.wants(v).filter(w => !w.file).map(w => ({ key: w.key.replace(/^.*?\n/, ''), open: w.open.map(a => (a === null ? 'none' : ArrayBuffer.isView(a) ? [...a] : a)) }));
			assert.deepEqual(wants.map(w => [w.key, w.open[0]]), (c.wants ?? []).map(w => [w.key, w.open[0]]), what);
			assert.ok(close(wants.flatMap(w => w.open.slice(1).flat()).filter(x => x !== 'none'), (c.wants ?? []).flatMap(w => w.open.slice(1).flat()).filter(x => x !== 'none')), what);
			const tg = { synth: core.Name, voice_data: { ...v, kept: kept.length ? kept : undefined } };
			assert.deepEqual(JSON.parse(F.text('tg', tg)).core[core.Name].voice_data, c.out, what);
		}
	}
});

test('TGs that play them: read as the Pi reads them, and written with nothing lost', () => {
	for (const core of others)
		for (const c of vectors(core).tgs) {
			const what = `${core.Name}: ${JSON.stringify(c.tg)}`;
			// (what is on the card alone, the Pi has)
			assert.deepEqual(F.checkTG(c.tg, 'tg[1].').warnings.filter(w => !w.includes('not here')).sort(), c.warnings, what);
			const { value } = F.read(file('tg', c.tg), 'tg'), out = JSON.parse(F.text('tg', value));
			assert.equal(value.synth, core.Name, what);
			if (c.plays !== undefined) assert.equal(value.voice_data.name, c.plays, what);
			else if (typeof c.out.core === 'object') assert.deepEqual(out.core, c.out.core, what);
			// (the editor writes what is at its default too)
			for (const [path, v] of leaves({ ...c.out, core: undefined })) assert.deepEqual(at(out, path), v, `${what}: ${path}`);
			for (const [path, v] of leaves({ ...out, core: undefined, format: undefined, kind: undefined, version: undefined }))
				if (at(c.out, path) === undefined) assert.deepEqual(v, schema.sections.tg.get(path)?.default, `${what}: ${path}`);
			assert.deepEqual(JSON.parse(F.text('tg', F.read(JSON.stringify(out), 'tg').value)), out, `${what}: again`);
		}
});

test('a bank of the card\'s: said, and named again in a file until the voice is another', () => {
	for (const core of others.filter(c => descriptions.find(d => d.name === c.Name).max_bank > c.banks.length)) {
		const own = { bank: core.banks.length + 2, voice: 5 };
		const { value, warnings } = F.read(file('tg', { synth: core.Name, core: { [core.Name]: own } }), 'tg');
		assert.match(warnings.join(), /bank: \d+ is on the Pi's card, not here/);
		assert.equal(value.voice_data.name, core.banks[0].voices[4].name);
		const out = tg => JSON.parse(F.text('tg', tg)).core[core.Name];
		assert.deepEqual(out(value), { ...own, voice_data: {} });
		assert.deepEqual(out(F.read(F.text('tg', value), 'tg').value), { ...own, voice_data: {} }, 'again');
		const changed = structuredClone(plain(value));
		put(changed.voice_data, slide(core), fieldOf(core, slide(core)).max);
		assert.deepEqual([out(changed).bank, out(changed).voice_data.name], [undefined, value.voice_data.name]);
	}
});

test('a performance of several synths: there and back, with one that is not here', () => {
	const roll = dice(7);
	for (const core of others) {
		const perf = { name: 'Mixed', tg: [{ channel: 1, voice_data: { name: 'Mine', algorithm: 3 } },
			{ synth: core.Name, channel: 2, volume: 70, core: { [core.Name]: { voice_data: core.fileVoice(anyVoice(core, null, roll)) } } },
			{ synth: 'nowhere', core: { nowhere: { voice: 3, voice_data: { a: 1 } } } }] };
		const { value, warnings, note } = F.read(file('performance', perf), 'performance');
		assert.deepEqual(warnings.filter(w => /^tg\[[23]\]/.test(w)), []);
		assert.equal(/TG 2/.test(note), false, note);
		const out = JSON.parse(F.text('performance', value));
		assert.deepEqual([out.tg[1].core, out.tg[1].synth, out.tg[2].core], [perf.tg[1].core, core.Name, perf.tg[2].core]);
		assert.equal(out.tg[0].voice_data.algorithm, 3);
		assert.equal(['synth', 'core'].some(k => k in out.tg[0]), false);
		for (const k of DX7.OwnKeys) assert.equal(k in out.tg[1], false, k);
		assert.equal(JSON.stringify(out).includes('sounds'), false);
		assert.deepEqual(JSON.parse(F.text('performance', F.read(JSON.stringify(out), 'performance').value)), out);
	}
});

test('what a page without the synth kept of it is this page\'s', () => {
	const old = perfFiles(schema, createCores(schema, M));
	for (const core of others) {
		const voice = { ...core.fileVoice(anyVoice(core, null, dice(3))), extra: 5 };
		const perf = file('performance', { name: 'Old', tg: [{ synth: core.Name, pan: 9, core: { [core.Name]: { voice_data: voice }, nowhere: { a: 1 } } }] });
		const edit = plain(old.read(perf, 'performance').value);
		assert.ok(DX7.valid(edit.tg[0].voice_data));
		const tg = F.older(edit.tg[0]);
		assert.deepEqual(plain(tg), plain(F.read(perf, 'performance').value.tg[0]));
		assert.deepEqual(F.older(tg), tg, 'once');
		assert.deepEqual(F.older(demo().tg[0]), demo().tg[0]);
		// and is not taken for damaged
		const valid = (v, x) => cores.of(x ?? {})?.valid(v) || !!x?.core?.[x.synth];
		const got = checked({ edit, synths: { [core.Name]: [{ label: 'A', value: core.initVoice() }, { label: 'B', value: 5 }] } }, 8, { readTG: F.older, voice: valid });
		assert.deepEqual([got.edit.tg[0].voice_data.name, got.synths[core.Name].length, got.damaged], [voice.name, 1, true]);
	}
});

// ---- the sound

test('every factory voice sounds, and as the same code does on this computer', async t => {
	for (const core of others) {
		const voices = core.banks.flatMap(b => b.voices);
		const native = spawnSync('bash', [fileURLToPath(here('native/native.sh')), core.Name], { encoding: 'utf8' });
		if (native.status === 2) t.diagnostic(`${core.Name}: only that they sound (${native.stderr.trim() || 'no g++'})`);
		else assert.equal(native.status, 0, native.stderr);
		const words = a => (a === null ? 'none' : ArrayBuffer.isView(a) ? `[ ${a.length} ${[...a].join(' ')}` : typeof a === 'string' ? `"${a}` : a);
		const made = [];
		const cases = voices.map(v => {
			const values = [...Float32Array.from(core.values(v))], [w, more] = core.wants(v);
			assert.equal(more, undefined, 'one thing at a time');
			if (!w) return `play ${values.length} ${values.join(' ')}`;
			values[w.at] = '$';
			// (each is the n-th that is made, so its number)
			if (made.includes(w.key)) { values[w.at] = made.indexOf(w.key) + 1; return `play ${values.length} ${values.join(' ')}`; }
			const n = made.push(w.key);
			return `${w.file ? `file ${w.file} ${fileURLToPath(here(`../site/cores/${w.file}`))}\n` : ''}call ${w.open[0]} ${w.open.length - 1} ${w.open.slice(1).map(words).join(' ')}\nuntil ${w.step} 2 ${n} 0\nplay ${values.length} ${values.join(' ')}`;
		}).join('\n');
		const buffer = native.status === 0 ? execFileSync(native.stdout.trim(), { input: cases, maxBuffer: 1 << 30 }) : null;
		const { P, prepare, log } = await rig(1);
		prepare.call('ed_tg_core', 0, core.number);
		// (the TG was a DX7, whose compressor is on; the page turns it off with the synth: library.js)
		const at = Array.from({ length: P._ed_tg_param_count() }, (_, i) => i).find(i => P.UTF8ToString(P._ed_tg_param_name(i)) === 'compressor.enabled');
		P._ed_tg_param(0, at, 0);
		P._ed_render();			// (it plays from the next chunk: its LFOs have run as long as the other's)
		const Chunks = 200;
		for (const [n, v] of voices.entries()) {
			const what = `${core.Name}: ${v.name}`, values = Float32Array.from(core.values(v));
			prepare.call('prepare', 0, values, core.wants(v));
			prepare.finish();
			assert.equal(prepare.busy, false, what);
			assert.equal(log.filter(c => c[0] === 'ed_voice_params').at(-1)[2].length, core.names.length, what);
			for (let c = 0; c < 4; c++) P._ed_render();		// (native.cpp's Settle)
			let most = 0, apart = 0;
			for (let c = 0; c < Chunks; c++) {
				if (c === 0) P._ed_keydown(0, 57, 100);
				if (c === Chunks / 2) P._ed_keyup(0, 57);
				const p = P._ed_render() >> 2;
				for (let i = 0; i < 256; i++) {
					const x = P.HEAPF32[p + i];
					most = Math.max(most, Math.abs(x));
					if (buffer) apart = Math.max(apart, Math.abs(x - buffer.readFloatLE(4 * (256 * (n * Chunks + c) + i))));
				}
			}
			// (one made of what another TG plays: there is none here)
			if (!(v.sound?.tg > 0)) assert.ok(most > 0.002, `${what}: silent (${most})`);
			if (buffer) t.diagnostic(`${what}: peak ${most.toFixed(3)}, ${(100 * apart / most).toFixed(4)}% apart`);
			assert.ok(apart < 5e-3 * Math.max(most, 0.01), `${what}: ${apart} apart, of ${most}`);
		}
	}
});

test('a TG goes to another synth and back: heard as each, and its voice sent once', async () => {
	const { P, sound, log, render, prepare } = await rig(2);
	const edit = demo(), tg = edit.tg[0], calls = name => log.filter(c => c[0] === name).length;
	const note = () => { sound.sync(edit); render(10); log.length = 0; sound.noteOn({ tg: 0 }, 57, 100); const x = render(100); sound.noteOff({ tg: 0 }, 57); sound.panic(); render(400); return x; };
	assert.ok(loudest(note()) > 0.01);
	const dx7 = tg.voice_data;
	for (const core of others) {
		Object.assign(tg, { synth: core.Name, voice_data: core.initVoice() });
		log.length = 0;
		sound.sync(edit);
		prepare.finish();
		// (what its voice names was not ready: it plays meanwhile, and then again)
		assert.deepEqual([calls('ed_tg_core'), calls('ed_voice_params'), calls('ed_load_voice')], [1, core.wants(tg.voice_data).length ? 2 : 1, 0]);
		log.length = 0;
		sound.sync(edit);
		assert.equal(log.length, 0, 'nothing changed, nothing sent');
		assert.ok(loudest(note()) > 0.01, core.Name);
		assert.equal(P._ed_voice_count(0), 0);
		// one parameter: one call
		const path = slide(core), f = fieldOf(core, path);
		put(tg.voice_data, path, at(tg.voice_data, path) === f.max ? f.min : f.max);
		sound.sync(edit);
		assert.deepEqual(log.filter(c => c[0].startsWith('ed_voice_param')).map(c => [c[0], c[1], c[2]]), [['ed_voice_param', 0, core.names.indexOf(path)]]);
		// one that something is made of: made again, and the voice given that
		const made = vectors(core).paths.find(p => !core.names.includes(p) && fieldOf(core, p).type === 'number');
		if (made) {
			const { at: place } = core.wants(tg.voice_data)[0], was = P._ed_voice_param_get(0, place);
			put(tg.voice_data, made, fieldOf(core, made).max);
			sound.sync(edit);
			prepare.finish();
			assert.notEqual(P._ed_voice_param_get(0, place), was, made);
		}
		assert.equal(P._ed_voice_param_get(0, core.names.indexOf(path)), Math.fround(core.values(tg.voice_data)[core.names.indexOf(path)]));
	}
	Object.assign(tg, { synth: undefined, voice_data: dx7 });
	log.length = 0;
	sound.sync(edit);
	assert.deepEqual([calls('ed_tg_core'), calls('ed_load_voice')], [1, 1]);
	assert.ok(loudest(note()) > 0.01);
});

test('the volumes that match, with a DX7 beside them', async () => {
	const m = await createMeter({ createEngine, schema, cores, engine: M, file: async name => coreBytes(name) });
	const tg = (core, volume) => ({ ...demo().tg[0], synth: core.first ? undefined : core.Name, voice_data: core.initVoice(), volume });
	for (const core of others) {
		const got = await m.match([tg(DX7, 100), tg(core, 60)]);
		assert.ok(got.every(Boolean) && Math.abs(got[0].lufs - got[1].lufs) < 1.5, JSON.stringify(got));
	}
});

// ---- the edit

test('undo and redo at random: the edit is as it was at each step', () => {
	const roll = dice(11), state = createState(demo(), { limit: 1e6 });		// (a kit is some 450 steps here)
	const now = () => plain(state.root), was = [now()];
	let place = 0;
	for (let n = 0; n < 600; n++) {
		const t = roll(3), core = cores.of(state.get(`tg.${t}`)), root = `tg.${t}`, before = now();
		const op = roll(8);
		if (op < 2 && place > 0) { state.undo(); place--; }
		else if (op < 3 && place < was.length - 1) { state.redo(); place++; }
		else {
			if (op === 3) {
				const to = cores.list[roll(cores.list.length)];
				if (to !== core) changeSynth(state, t, core, to, to.initVoice());
			} else if (op === 4) setTree(state, `${root}.voice_data`, core.first ? { ...core.initVoice(), name: `D${roll(99)}` } : anyVoice(core, null, roll));
			else if (op === 5) setTree(state, root, pasteInto(plain(state.get(`tg.${roll(3)}`)), before.tg[t]));
			else if (core.first) state.set(`${root}.voice_data.algorithm`, 1 + roll(32));
			else {
				const names = vectors(core).paths, v = anyVoice(core, null, roll), p = names[roll(names.length)];
				state.set(`${root}.voice_data.${p}`, at(v, p));
			}
			if (equal(now(), before)) continue;
			// (a paste and a pick by leaves are many steps here, with no begin and end: taken as one by the page)
			while (state.history().length > place + 1) { const steps = state.history(), b = steps.pop(); steps.at(-1).changes.push(...b.changes); }
			was.length = ++place;
			was.push(now());
		}
		assert.ok(equal(now(), was[place]), `step ${n}`);
		for (const tg of now().tg) assert.ok(cores.of(tg).valid(tg.voice_data));
	}
	while (state.undo());
	assert.ok(equal(now(), demo()), 'all the way back');
});

test('a synth left and come back to has the voice that it had', () => {
	const state = createState(demo()), mine = plain(state.get('tg.0.voice_data'));
	mine.name = 'MINE';
	setTree(state, 'tg.0.voice_data', mine);
	const text = F.text('performance', state.root);
	for (const core of others) {
		changeSynth(state, 0, DX7, core, core.initVoice());
		const path = `tg.0.voice_data.${slide(core)}`, f = fieldOf(core, slide(core));
		state.set(path, f.min);
		changeSynth(state, 0, core, DX7, DX7.initVoice());
		assert.deepEqual(plain(state.get('tg.0.voice_data')), mine);
		assert.equal(F.text('performance', state.root), text, 'and the file is as if it had not been away');
		changeSynth(state, 0, DX7, core, core.initVoice());
		assert.equal(state.get(path), f.min);
		changeSynth(state, 0, core, DX7, DX7.initVoice());
	}
});

test('the compressor is on for the DX7 and off for the others, until it is turned', () => {
	for (const core of others.filter(c => c.tone.has('compressor.enabled'))) {
		const state = createState(demo()), path = 'tg.0.compressor.enabled';
		state.set(path, true);
		changeSynth(state, 0, DX7, core, core.initVoice());
		assert.equal(state.get(path), false);
		changeSynth(state, 0, core, DX7, DX7.initVoice());
		assert.equal(state.get(path), true);
		state.set(path, false);
		changeSynth(state, 0, DX7, core, core.initVoice());
		assert.equal(state.get(path), false);
	}
});

// ---- the panel

test('the panel has every parameter once, and no setting that the synth does nothing by', () => {
	for (const core of others) {
		const { tab, schema: s } = core.panel(layout.tg), placed = { voice: [], tg: [] };
		const walk = (section, it) => {
			if (it === null) return;
			if (typeof it === 'string') placed[section].push(it);
			else if (it.row) it.row.forEach(x => walk(section, x));
			else if (it.lfo || it.scaling) return;		// (its rows are items too)
			else if (it.path) placed[it.schema ?? section].push(it.path);
			else if (!it.widget) placed[section].push(...refsOf(it));
		};
		for (const g of tab.groups) [...g.items, g.header ?? null].forEach(it => walk(g.schema, it));
		for (const k of ['voice', 'tg']) {
			assert.equal(new Set(placed[k]).size, placed[k].length, `${core.Name}: ${k}: twice`);
			assert.deepEqual([...placed[k]].sort(), [...s.sections[k].keys()].filter(p => !tab.omit.tg.includes(p)).sort(), `${core.Name}: ${k}`);
		}
		for (const p of descriptions.find(d => d.name === core.Name).omit) assert.equal(s.sections.tg.has(p), false);
	}
});

test('a group is shown by its shape', () => {
	const row = (path, kind = 'number') => ({ path, kind, label: path, min: 0, max: 9 });
	const four = ['attack', 'decay', 'sustain', 'release'].map(p => row(p));
	const shape = groups => arrange(groups).map(c => [c.label, c.items.map(i => (i.stages ? i.stages.map(r => r.path[0]).join('') : i.path))]);
	assert.deepEqual(shape([{ name: '', label: 'Voice', rows: [row('a'), ...four, row('b')] }, { name: 'none', label: 'None', rows: [] }]),
		[['Voice', ['a', 'b']], ['Envelope', ['adsr']]]);
	assert.deepEqual(shape([{ name: 'eg', label: 'EG 1', rows: [row('a'), ...four, row('b')] }]), [['EG 1', ['a', 'adsr', 'b']]]);
	assert.deepEqual(shape([{ name: 'eg', label: 'EG', rows: four.slice(1) }]), [['EG', ['decay', 'sustain', 'release']]]);
	assert.deepEqual(shape([{ name: 'eg', label: 'EG', rows: [row('attack', 'choice'), ...four.slice(1)] }])[0][1].length, 4);
	// (a DX7's: src/audio/dx7notes.h)
	const eight = ['rate', 'level'].flatMap(w => [1, 2, 3, 4].map(n => row(w + n)));
	const forms = rows => arrange([{ name: 'x', label: 'X', rows }])[0].items.map(i => i.form ?? (i.scaling ? 'scaling' : i.lfo ? 'lfo' : i.path));
	assert.deepEqual(forms(eight), ['line']);
	assert.deepEqual(forms([...eight, row('range')]), ['pitch']);
	const scaled = ['output_level', 'breakpoint', 'left_depth', 'right_depth', 'left_curve', 'right_curve'];
	assert.deepEqual(forms([...eight, ...scaled.map(p => row(p)), row('b')]), ['amp', 'scaling', ...scaled, 'b']);
	assert.deepEqual(forms([{ ...row('wave', 'choice'), choices: ['sine'] }, row('speed'), row('delay')]), ['lfo', 'wave', 'speed', 'delay']);
});

test('no synth is named outside its own folder, but the DX7 in the registry', () => {
	const repo = fileURLToPath(here('../../'));
	const files = execFileSync('git', ['ls-files', '-co', '--exclude-standard', 'patch_editor/site', 'patch_editor/wasm', 'patch_editor/tests',
		'tools/editor-core-vectors.lua', 'src/lua/describe.lua'], { cwd: repo, encoding: 'utf8' }).split('\n')
		.filter(f => /\.(js|mjs|cpp|h|sh|lua|html|css)$/.test(f) && !/site\/(engine\.mjs|help\.html)$|core\/dexed\/|patch_editor\/site\/cores\/|\.test\.mjs$/.test(f));
	assert.ok(files.length > 50);
	const names = readdirSync(`${repo}src/cores`, { withFileTypes: true }).filter(d => d.isDirectory() && d.name !== 'dexed').map(d => d.name);
	const named = new RegExp(`['"\`](${names.join('|')})['"\`]|cores/(${names.join('|')})\\b`);
	const found = files.flatMap(f => readFileSync(repo + f, 'utf8').split('\n').flatMap((l, i) => (named.test(l) ? [`${f}:${i + 1}: ${l.trim()}`] : [])));
	assert.deepEqual(found, []);
	const dexed = files.filter(f => f.startsWith('patch_editor/site/js/') && /dexed\/|['"`]dexed['"`]/.test(readFileSync(repo + f, 'utf8').replace(/^\s*\/\/.*$/gm, '')));
	assert.deepEqual(dexed, ['patch_editor/site/js/core/core.js']);
});

test('a synth\'s own settings of a TG: in its table in a file, sent to the engine, and there when it is back', async () => {
	for (const core of others.filter(c => c.settings.size)) {
		const [path, f] = [...core.settings][0], key = path.split('.')[1], v = f.choices?.at(-1) ?? f.max;
		const state = createState(demo()), text = F.text('performance', state.root);
		changeSynth(state, 0, DX7, core, core.initVoice());
		state.set(`tg.0.${path}`, v);
		const out = JSON.parse(F.text('performance', state.root)).tg[0];
		assert.deepEqual([out.core[core.Name][key], core.Name in out], [v, false]);
		assert.equal(at(F.read(file('tg', out), 'tg').value, path), v);
		const { sound, P } = await rig(2), place = core.names.indexOf(key);
		sound.sync(state.root);
		assert.equal(P._ed_voice_param_get(0, place), core.values(core.initVoice(), state.get('tg.0'))[place]);
		assert.notEqual(P._ed_voice_param_get(0, place), core.values(core.initVoice(), {})[place]);
		changeSynth(state, 0, core, DX7, DX7.initVoice());
		assert.equal(F.text('performance', state.root), text);
		changeSynth(state, 0, DX7, core, core.initVoice());
		assert.equal(state.get(`tg.0.${path}`), v);
	}
});

test('a choice that is a sum of bits: each button', () => {
	// (three bits, then one alone: the choices' places 0 to 8)
	const on = at => [0, 1, 2, 3].map(i => +bitOn(at, i, 3)).join('');
	assert.deepEqual([0, 1, 3, 7, 8].map(on), ['0000', '1000', '1100', '1110', '0001']);
	assert.deepEqual([pressed(0, 1, 3), pressed(2, 0, 3), pressed(3, 1, 3), pressed(5, 3, 3), pressed(8, 3, 3), pressed(8, 2, 3)], [2, 3, 1, 8, 0, 4]);
	for (const core of others)
		for (const g of core.panel(layout.tg).tab.groups) for (const it of g.items.filter(i => i.bits))
			assert.equal(fieldOf(core, it.path).choices.length, 2 ** it.bits.length + (it.alone?.length ?? 0), it.path);
});

test('parts that are many: an array of them, each called by what it is now', () => {
	for (const d of descriptions) for (const g of d.groups.filter(g => g.by)) {
		const core = cores.of({ synth: d.name }), { tab } = core.panel(layout.tg);
		const cards = tab.groups.filter(x => x.area === 'array');
		assert.deepEqual([cards.length, new Set(cards.map(c => c.across)).size, cards[0].across], [g.count, 1, g.by]);
		assert.ok(!g.called || cards.every(c => c.called));
	}
	// (the menus' names of the same: corespec.lua, tests/core-drums.sh)
	const group = { called: { from: 'key', to: 'last', layer: 'layer', sounds: ['tone', 'noise'], names: { 37: 'Side stick', 38: 'Snare', 39: 'Clap', 40: 'Snare' } } };
	const name = (v, n = 1) => called(group, n, p => ({ key: 37, last: 40, layer: 0, tone: 99, noise: 0, ...v })[p]);
	assert.deepEqual([name({}), name({ last: 37 }), name({ last: 0 }), name({ layer: 3 }), name({ layer: 1 }), name({ tone: 0 }), name({ key: 24, last: 24 })],
		['Snare', 'Side stick', 'Side stick', 'Layer of 3', 'Snare', 'Free', 'C0']);
});
