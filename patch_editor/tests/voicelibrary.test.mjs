// The voice library (js/voicelibrary.js): what is in a .syx and a zip, what is found, and the
// voice it gives; and how loud a TG is (js/loudness.js): the measure against a known sound, the
// volume that matches.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { deflateRawSync } from 'node:zlib';
import createEngine from '../site/engine.mjs';
import { completeSchema } from '../site/js/schema.js';
import { createCores } from '../site/js/core/core.js';
import { createVoiceLibrary, unzip, voicesIn } from '../site/js/voicelibrary.js';
import { createMeter, loudest } from '../site/js/loudness.js';

const M = await createEngine();
M._ed_init(48000, 8, 16, 0);
const schema = completeSchema(JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')), M);
const cores = createCores(schema, M), core = cores.first, D = core.voices;
const S = schema.sections;
const rom = JSON.parse(readFileSync(new URL('../site/demo/rom.json', import.meta.url), 'utf8')).voices;
const library = () => createVoiceLibrary({ unpack: D.unpacked });
const single = v => D.toSysex(D.fromTable(v).bytes, 1);
const named = (v, name) => ({ ...v, name });

// a zip of files { name: bytes }: every other one packed
function zip(files) {
	const parts = [], heads = [];
	let at = 0;
	Object.entries(files).forEach(([name, bytes], i) => {
		const n = new TextEncoder().encode(name), method = i % 2 ? 0 : 8;
		const data = method ? deflateRawSync(bytes) : bytes;
		const local = new Uint8Array(30 + n.length), head = new Uint8Array(46 + n.length);
		const l = new DataView(local.buffer), h = new DataView(head.buffer);
		l.setUint32(0, 0x04034b50, true); l.setUint16(8, method, true); l.setUint32(18, data.length, true); l.setUint16(26, n.length, true);
		local.set(n, 30);
		h.setUint32(0, 0x02014b50, true); h.setUint16(10, method, true); h.setUint32(20, data.length, true);
		h.setUint32(24, bytes.length, true); h.setUint16(28, n.length, true); h.setUint32(42, at, true);
		head.set(n, 46);
		parts.push(local, data);
		heads.push(head);
		at += local.length + data.length;
	});
	const end = new Uint8Array(22), e = new DataView(end.buffer);
	e.setUint32(0, 0x06054b50, true); e.setUint16(10, heads.length, true); e.setUint32(16, at, true);
	return Uint8Array.from([...parts, ...heads, end].flatMap(p => [...p]));
}
const joined = (...a) => Uint8Array.from(a.flatMap(x => [...x]));

test('what is in a .syx', () => {
	const bank = D.toBank(rom);
	assert.equal(voicesIn(bank).length, 32);
	assert.equal(voicesIn(bank)[0].name, rom[0].name.trimEnd());
	assert.equal(voicesIn(bank.subarray(6, 6 + 4096)).length, 32);		// (a bare one)
	const both = joined([1, 2, 3], single(rom[4]), bank, [0xF0, 0x43, 0], single(rom[5]));
	assert.deepEqual([voicesIn(both).length, voicesIn(both)[0].name, voicesIn(both).at(-1).name], [34, rom[4].name.trimEnd(), rom[5].name.trimEnd()]);
	assert.equal(voicesIn(bank.subarray(0, 4000)).length, 0);
});

test('zips, folders, and what is found', async () => {
	const L = library();
	const pack = zip({ 'Old/ROM1A.syx': D.toBank(rom), 'Old/readme.txt': new Uint8Array(5), 'New/Yamaha/Brass Set.SYX': joined(single(named(rom[0], 'Fanfare')), single(named(rom[7], 'Glass'))) });
	assert.deepEqual((await unzip(pack)).map(f => f.name), ['Old/ROM1A.syx', 'Old/readme.txt', 'New/Yamaha/Brass Set.SYX']);
	assert.equal(await L.add('mine.zip', pack), 34);
	assert.equal(await L.add('lead.syx', single(named(rom[9], 'My Lead'))), 1);
	assert.deepEqual([L.count, L.files.map(f => f.voices)], [35, [34, 1]]);
	const names = text => L.find(text).found.map(L.name);
	assert.deepEqual(names('my LEAD'), ['My Lead']);
	assert.equal(L.find('').found.filter(id => L.name(id) === 'My Lead').length, 0);	// (the ROM's sound, once)
	assert.equal(L.find('').total, L.sounds);
	assert.ok(names('brass').length >= 3 && names('brass')[0].includes('BRASS'));
	assert.deepEqual(names('yamaha glass'), ['Glass']);
	assert.deepEqual(names('yamaha nothing'), []);
	assert.equal(L.where(L.find('rom1a brass 1').found[0]), 'mine/Old/ROM1A, 1');
	assert.deepEqual([L.find('brass', 1).found.length, L.find('brass', 1).total], [1, names('brass').length]);
	assert.deepEqual(D.toTable(L.bytes(0)), D.toTable(D.fromTable(rom[0]).bytes));
	assert.equal(await L.add('mine.zip', D.toBank(rom.slice(0, 2))), 32);	// (in place of the one of its name)
	assert.equal(L.count, 33);
	L.remove('mine.zip');
	assert.deepEqual([L.count, names('lead')], [1, ['My Lead']]);
	assert.equal(await L.add('no.syx', new Uint8Array(100)), 0);
	await assert.rejects(L.add('bad.zip', Uint8Array.of(0x50, 0x4B, 3, 4, 0, 0)), /zip/);
	await assert.rejects(unzip(pack.subarray(0, pack.length - 30)), /zip/);
});

test('a single dump plays as a bank\'s voice does', async () => {
	const L = library(), voice = { ...rom[10], ops: rom[10].ops.map((o, i) => ({ ...o, on: true })) };
	await L.add('one.syx', single(voice));
	assert.deepEqual(D.toTable(L.bytes(0)), D.toTable(D.fromTable(voice).bytes));	// (its operators are on)
	const odd = single(voice);
	odd[6 + 11] = 9; odd[6 + 142] = 7;		// (past their ranges: held to them)
	await L.add('odd.syx', odd);
	const t = D.toTable(L.bytes(1));
	assert.ok(S.op.get('left_curve').choices.includes(t.ops[5].left_curve) && S.voice.get('lfo.wave').choices.includes(t.lfo.wave), JSON.stringify(t));
});

test('a zip with a damaged file: the others are there, and it can be forgotten', async () => {
	const L = library(), damaged = [];
	const pack = zip({ 'a.syx': D.toBank(rom), 'b.syx': single(named(rom[1], 'Two')), 'c.syx': D.toBank(rom), 'd.syx': single(named(rom[2], 'Four')) });
	const at = pack.findIndex((b, i) => i > 0 && b === 0x50 && pack[i + 1] === 0x4B && pack[i + 2] === 3 && pack.subarray(i + 30, i + 35).every((c, k) => c === 'c.syx'.charCodeAt(k)));
	pack.fill(0xFF, at + 35, at + 41);
	assert.equal(await L.add('p.zip', pack, damaged), 34);
	assert.deepEqual([damaged, L.files.map(f => f.voices), L.find('four').total], [['c.syx'], [34], 1]);
	L.remove('p.zip');
	assert.equal(L.count, 0);
});

test('two files of a name: both are kept, the same one once', async () => {
	const L = library(), a = D.toBank(rom), b = single(named(rom[3], 'Other'));
	for (const bytes of [a, b, a, b]) await L.add(L.nameFor('bank.syx', bytes), bytes);
	assert.deepEqual(L.files.map(f => [f.name, f.voices]).sort(), [['bank (2).syx', 1], ['bank.syx', 32]]);
	assert.equal(L.nameFor('noend', a), 'noend');
});

test('the measure: a sine of 1 kHz at full scale is -3 LUFS, on both sides 0', () => {
	const sine = Float32Array.from({ length: 48000 }, (_, i) => Math.sin(2 * Math.PI * 1000 * i / 48000));
	assert.ok(Math.abs(loudest(sine, new Float32Array(48000)) + 3.01) < 0.05);
	assert.ok(Math.abs(loudest(sine, sine)) < 0.05);
	assert.equal(loudest(new Float32Array(48000)), -Infinity);
	const low = Float32Array.from({ length: 48000 }, (_, i) => Math.sin(2 * Math.PI * 40 * i / 48000));
	assert.ok(loudest(low, low) < -4);
});

test('how loud a TG is, and the volumes that match', async () => {
	const meter = await createMeter({ createEngine, schema, cores, engine: M });
	const tg = (v, volume, more) => ({ voice_data: structuredClone(rom[v]), volume, compressor: { enabled: false }, ...more });
	const Strings = 5;		// (a steady one: others beat, each time their own way)
	const loud = meter.tg(tg(Strings, 100)), soft = meter.tg(tg(Strings, 50));
	assert.ok(loud < 0 && loud > -40 && Math.abs(loud - soft - 6.02) < 0.3, `${loud}, ${soft}`);
	assert.equal(meter.tg(tg(0, 0)), -Infinity);
	assert.ok(Math.abs(meter.tg(tg(Strings, 100, { pan: 0, delay_ms: 50 })) - loud) < 0.3);
	assert.ok(Number.isFinite(meter.tg(tg(0, 100, { note_low: 100, note_high: 110, velocity_high: 20 }))));
	const v = meter.volume(tg(Strings, 50), loud);
	assert.ok(Math.abs(v.volume - 100) <= 3 && Math.abs(v.lufs - loud) < 0.4, JSON.stringify(v));
	const tgs = [tg(0, 100), tg(10, 100), tg(5, 30), tg(3, 0), tg(12, 90, { compressor: { enabled: true, threshold: -30 } }), tg(0, 60, { synth: 'sid' })];
	let last = 0;
	const matched = await meter.match(tgs, (done, of) => { last = done / of; });
	assert.equal(last, 1);
	assert.deepEqual([matched[3], matched[5]], [null, null]);		// (silent; another synth's, not heard here)
	const now = matched.filter(Boolean).map(m => m.lufs);
	assert.ok(Math.max(...now) - Math.min(...now) < 2, now.join());
	assert.ok(matched.every(m => !m || (m.volume >= 1 && m.volume <= 127)));
	const before = [0, 1, 2, 4].map(i => meter.tg(tgs[i]));
	assert.ok(Math.max(...before) - Math.min(...before) > 6);
});
