// DX7 files (site/js/core/dexed/dx7.js) against the golden vectors: what the Pi's own
// patch.lua gives (vectors/dx7.json, from tests/make-vectors.sh).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import createEngine from '../site/engine.mjs';
import { completeSchema } from '../site/js/schema.js';
import { dx7, nearestDX7 } from '../site/js/core/dexed/dx7.js';

const V = JSON.parse(readFileSync(new URL('vectors/dx7.json', import.meta.url), 'utf8'));
const M = await createEngine();
M._ed_init(48000, 8, 16, 0);
const schema = completeSchema(JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')), M);
const scratch = M._malloc(16);
const D = dx7(schema, { tx81zFreq: ext => { M.HEAPU8.set(ext, scratch); return M._ed_tx81z_freq(scratch); } });

const bytes = h => Uint8Array.from(h.match(/../g) ?? [], x => parseInt(x, 16));
const hex = b => [...b].map(x => x.toString(16).toUpperCase().padStart(2, '0')).join('');

test('the bytes\' ranges are the engine\'s', () => {
	assert.deepEqual([...D.maxes], V.maxes);
});

test('the ROM: to a table, back, and a single voice dump', () => {
	for (const [i, r] of V.rom.entries()) {
		const t = D.toTable(bytes(r.bytes));
		assert.deepEqual(t, r.table, `voice ${i + 1}`);
		assert.equal(hex(D.fromTable(t).bytes), r.bytes, `voice ${i + 1} back`);
		assert.equal(hex(D.toSysex(bytes(r.bytes), 1)), r.sysex, `voice ${i + 1} dump`);
		assert.equal(hex(D.fromSysex(bytes(r.sysex))), r.bytes);
	}
	assert.equal(hex(D.toBank(V.rom.map(r => r.table), 1)), V.rom_bank);
	assert.equal(hex(D.toBank(V.rom.map(r => bytes(r.bytes)), 1)), V.rom_bank);
	assert.deepEqual(D.read(bytes(V.rom_bank)).bank, V.rom.map(r => r.table));
});

test('tables that leave fields out, or are not valid', () => {
	for (const [i, c] of V.tables.entries()) {
		if (c.error) {
			assert.throws(() => D.fromTable(c.table), `case ${i + 1} (${JSON.stringify(c.table)})`);
			continue;
		}
		const r = D.fromTable(c.table);
		assert.equal(hex(r.bytes), c.bytes, `case ${i + 1}`);
		assert.equal(r.ext, c.ext, `case ${i + 1}: extension`);
	}
	const label = path => schema.sections.op.get(path).label;
	assert.deepEqual(D.lost(V.tables.find(c => c.ext).table), [`OP2: ${label('wave')} W5`, `OP6: ${label('amount_velocity')} 3`, `OP6: ${label('eg_shift')} 48 dB`]);
	assert.deepEqual(D.lost({ algorithm: 40, random_pitch: 5, pitch_eg_velocity: true, ops: [{ key_curve: 4, tx81z: { mode: 'fixed', coarse: 3 } }] }), [
		'Algorithm 40 (a script\'s: a DX7 has 32)', ...[['tx81z.mode', ' fixed'], ['key_curve', ' 4']].map(([p, v]) => `OP1: ${label(p)}${v}`),
		`${schema.sections.voice.get('random_pitch').label} 5`, schema.sections.voice.get('pitch_eg_velocity').label]);
	assert.deepEqual(D.lost(V.rom[0].table), []);
});

test('single voice dumps, and broken ones', () => {
	for (const [i, c] of V.sysex.entries()) {
		if (c.error) assert.throws(() => D.fromSysex(bytes(c.data)), `case ${i + 1}`);
		else assert.equal(hex(D.fromSysex(bytes(c.data))), c.bytes);
	}
	assert.deepEqual(D.read(bytes(V.sysex[0].data)).voice, V.rom[10].table);
});

test('banks: junk in spare bits, bare data, wrong headers; import then export', () => {
	for (const b of V.banks) {
		const data = bytes(b.data);
		if (b.error) { assert.throws(() => D.read(data).bank, b.name); continue; }
		const list = D.read(data).bank;
		assert.deepEqual(list.slice(0, 2), b.tables, b.name);
		assert.equal(hex(D.toBank(list, 1)), b.rebank, `${b.name} again`);
		assert.equal(list.length, 32);
	}
	// the ROM's bank, in and out, byte for byte
	assert.equal(hex(D.toBank(D.read(bytes(V.rom_bank)).bank, 1)), V.rom_bank);
	// any number of either, one after another
	const one = bytes(V.sysex[0].data), both = Uint8Array.from([...one, ...bytes(V.rom_bank), ...one]);
	assert.deepEqual([D.read(Uint8Array.from([...one, ...one])).bank.length, D.read(both).bank.length], [2, 34]);
	assert.deepEqual(D.read(both).bank.at(-1), V.rom[10].table);
	// a script's algorithm: a DX7's in its place, as voices.pack
	assert.equal(hex(D.toBank([V.script_bank.table], 1)), V.script_bank.bank);
	assert.equal(D.read(bytes(V.script_bank.bank)).bank[0].algorithm, 1);
	assert.throws(() => D.read(new Uint8Array(10)), /not a DX7 voice or bank/);
});

test('the DX7 frequency nearest a TX81Z\'s', () => {
	for (const n of V.nearest) assert.deepEqual(nearestDX7(n.mode, n.x), [n.coarse, n.fine], `${n.mode} ${n.x}`);
	// a voice on the TX81Z's ratios keeps the DX7's nearest (here 1.00: coarse 4 is the ratio 1)
	const r = D.fromTable({ ops: [{ tx81z: { mode: 'ratio', coarse: 4 }, coarse: 9, fine: 9 }] });
	assert.deepEqual([...r.bytes.subarray(5 * 21 + 17, 5 * 21 + 20)], [0, 1, 0]);
	assert.equal(r.ext, true);
});

test('the extension\'s bytes: kept to the schema\'s ranges, never throwing', () => {
	const x = schema.ext.at, op = schema.sections.op;
	const b = D.extBytes({ amount_velocity: 9, tx81z: { mode: 'fixed', coarse: 999, fine: -3, range: 99 } }).bytes;
	assert.equal(b[x.amount_velocity], op.get('amount_velocity').max);
	assert.deepEqual([b[x['tx81z.coarse']], b[x['tx81z.fine']], b[x['tx81z.range']]],
		[op.get('tx81z.coarse').max, 0, op.get('tx81z.range').max]);
	assert.equal(b[x['tx81z.mode']], op.get('tx81z.mode').choices.indexOf('fixed'));
	assert.deepEqual([...D.initVoice.subarray(145, 155)].map(c => String.fromCharCode(c)).join(''), 'INIT VOICE');
});
