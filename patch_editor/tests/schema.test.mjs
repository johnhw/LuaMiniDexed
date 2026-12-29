// The schema (made from the Pi's Lua), the engine and the layout agree.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import createEngine from '../site/engine.mjs';
import { completeSchema, fxNumber } from '../site/js/schema.js';

const read = f => JSON.parse(readFileSync(new URL(`../site/${f}`, import.meta.url), 'utf8'));
const raw = read('schema.json'), layout = read('layout.json');
const engine = await createEngine();
engine._ed_init(48000, 8, 16, 0);		// (the effects' tables are the started engine's)
const schema = completeSchema(raw, engine);

test('the effects are the engine\'s, valued as a performance file has them', () => {
	const fx = schema.sections.effects;
	assert.equal(fx.get('reverb.type').default, 'plate');
	assert.deepEqual(fx.get('reverb.type').choices, ['plate', 'dattorro']);
	assert.equal(fx.get('delay.enabled').type, 'bool');
	assert.equal(fx.get('delay.enabled').default, true);
	assert.equal(fx.get('delay.feedback').max, 0.95);		// (tidied: 0.949999988 in C++)
	assert.equal(fx.get('delay.time_left').log, true);
	assert.equal(fx.get('delay.time_left').unit, 'ms');
	// (as the Pi's fx.lua has them: whole steps for this one alone)
	const stages = [7, 6.9, 2.9, 99].map(v => fxNumber(fx.get('phaser.stages'), v));
	assert.deepEqual(stages, [8, 6, 2, 12]);
	assert.equal(fxNumber(fx.get('phaser.depth'), 0.33), 0.33);
	assert.equal(fx.get('reverb.dattorro.freeze').type, 'bool');
	for (const f of fx.values())
		if (f.type === 'number') assert.ok(f.default >= f.min && f.default <= f.max, f.path);
});

test('a voice byte has the engine\'s range: as many choices as values', () => {
	for (const s of ['voice', 'op'])
		for (const f of schema.sections[s].values()) {
			if (f.byte === undefined) continue;
			const max = engine._ed_voice_byte_max(f.byte);
			if (f.type === 'number') assert.ok(f.max > f.min, f.path);
			else if (f.type === 'choice') assert.equal(f.choices.length, max + 1, f.path);
			else if (f.type === 'bool') assert.equal(max, 1, f.path);
		}
	// as the DX7 has them
	const op = schema.sections.op;
	assert.deepEqual([op.get('level').max, op.get('detune').min, op.get('detune').max, op.get('coarse').max], [99, -7, 7, 31]);
	const v = schema.sections.voice;
	assert.deepEqual([v.get('algorithm').min, v.get('algorithm').max, v.get('transpose').min, v.get('transpose').max], [1, 128, -24, 24]);
});

test('defaults are in range', () => {
	for (const s of Object.values(schema.sections))
		for (const f of s.values()) {
			if (f.type === 'number' && f.min !== undefined)
				assert.ok(f.default >= f.min && f.default <= f.max, `${f.path}: ${f.default}`);
			if (f.type === 'choice')
				assert.ok((f.values ?? f.choices).includes(f.default), `${f.path}: ${f.default}`);
		}
	for (const w of schema.waves.values())
		for (const p of w.params) assert.ok(p.default >= p.min && p.default <= p.max, `${w.name}.${p.path}`);
});

test('the layout places every field, and only the schema\'s', () => {
	for (const tab of Object.values(layout).filter(t => t.groups)) {
		const used = new Map();
		const use = (s, p) => { assert.ok(schema.sections[s].has(p), `${s}.${p} not in the schema`); (used.get(s) ?? used.set(s, new Set()).get(s)).add(p); };
		for (const [s, paths] of Object.entries(tab.omit ?? {})) paths.forEach(p => use(s, p));
		const walk = (s, items) => items.forEach(it => {
			if (typeof it === 'string') use(s, it);
			else if (it.row) walk(s, it.row);
			else if (it.envelope) {		// its eight fields
				const pre = it.path ? `${it.path}.` : '';
				for (const w of ['rates', 'levels']) for (let i = 0; i < 4; i++) use(s, `${pre}${w}.${i}`);
				if (it.envelope === 'pitch') assert.ok(schema.sections[s].has(it.range), 'a pitch envelope\'s range');
			} else if (it.path) {
				use(s, it.path);
				if (it.names) assert.equal(it.names.length, schema.sections[s].get(it.path).choices.length,
					`${s}.${it.path}: a name for each choice`);
			}
		});
		for (const g of tab.groups) walk(g.schema, [...(g.items ?? []), ...(g.header ? [g.header] : [])]);
		for (const s of used.keys())
			for (const p of schema.sections[s].keys()) assert.ok(used.get(s).has(p), `${s}.${p} not placed: it would show under Other`);
	}
});
