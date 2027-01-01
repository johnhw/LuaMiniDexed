// The editor's JSON files (site/js/perffile.js) and voices as the Pi keeps
// them (dx7.js normalize), against the golden vectors: what the Pi's own
// patch.lua, perffile.lua and perfjson.lua give (vectors/dx7.json, from
// tests/make-vectors.sh). Then round trips: export, import, export again
// gives the same text.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createCores } from '../site/js/core/core.js';
import { perfFiles } from '../site/js/perffile.js';
import { setTree } from '../site/js/library.js';
import { createState } from '../site/js/state.js';
import { put } from '../site/js/util.js';
import { F as Every, M, text, schema } from './site.mjs';

const V = JSON.parse(readFileSync(new URL('vectors/dx7.json', import.meta.url), 'utf8'));
// (a page with the DX7 alone: the others are synths that it does not have)
const cores = createCores(schema, M), core = cores.first, D = core.voices;
const S = schema.sections;
const F = perfFiles(schema, cores, { tgs: 8 });
const demoText = text('demo/performance.json');

test('voices as the Pi keeps them', () => {
	for (const [i, c] of V.normal.entries()) {
		const what = `case ${i + 1} (${JSON.stringify(c.table)})`;
		if (c.error) assert.throws(() => D.normalize(c.table), what);
		else assert.deepEqual(D.normalize(c.table), c.normal, what);
	}
});

test('a wave not known is warned of, and plays the sine', () => {
	const said = [];
	const t = D.normalize({ ops: [{ wave: 'nothing' }] }, w => said.push(w));
	assert.deepEqual(said, ['ops[1].wave: no wave nothing: the sine']);
	assert.equal(t.ops[0].wave, undefined);
});

test('a file\'s TGs, read as the Pi reads them', () => {
	for (const [i, c] of V.tgs.entries()) {
		const what = `case ${i + 1} (${JSON.stringify(c.tg).slice(0, 120)})`;
		const { tg, warnings } = F.checkTG(c.tg, 'tg[1].');
		const cut = warnings.map(w => (w.match(/^(tg\[1\]\.voice_data):/)?.[1] ?? w)).sort();
		assert.deepEqual(tg, Array.isArray(c.out) ? {} : c.out, what);
		assert.deepEqual(cut, c.warnings, what);
	}
});

test('a TG that plays another synth is kept as it is', () => {
	const pad = { synth: 'pad', channel: 3, volume: 80, core: { pad: { bank: 2, voice_data: { name: 'Mine', filter: { cutoff: 50 } } } } };
	const { value, warnings, note } = F.read(JSON.stringify({ format: 'minidexed', kind: 'performance', version: 1, tg: [{ channel: 1 }, pad] }), 'performance');
	assert.deepEqual(warnings.filter(w => w.startsWith('tg[2]')), []);		// (nothing of it is wrong)
	assert.match(note, /^TG 2 plays the synth pad/);
	assert.deepEqual([cores.foreign(value.tg[1]), cores.foreign(value.tg[0]), cores.foreign({ synth: 'dexed' })], ['pad', null, null]);
	assert.equal(value.tg[1].cutoff, 99, 'the edit gives it every setting');
	const back = JSON.parse(F.text('performance', value)).tg[1];
	assert.deepEqual([back.synth, back.core, back.volume, back.channel], ['pad', pad.core, 80, 3]);
	assert.equal('cutoff' in back || 'voice' in back || 'filter' in back, false, 'none of the DX7\'s');
});

test('what is not understood is written again, unless it was changed', () => {
	const file = { format: 'minidexed', kind: 'performance', version: 1, name: 'Newer', sparkle: { a: 1 },
		effects: { reverb: { size: 0.5, glitter: 3 }, shimmer: { depth: [1, 2] } },
		tg: [{ channel: 1, volume: 200, glow: 5, pan: 'left', filter: { mode: 'comb', shine: 2 },
			voice_data: { name: 'X', aura: { x: 1 }, ops: [{ wave: 'mywave', myparam: 4, level: 50 }, { level: 60, halo: [1, 2] }, {}, {}, {}, {}] } }] };
	const read = () => F.read(JSON.stringify(file), 'performance');
	const text = value => JSON.parse(F.text('performance', value));
	const { value, warnings } = read();
	assert.ok(warnings.some(w => w.includes('glow')) && warnings.some(w => w.includes('no wave mywave')));
	const out = text(value), tg = out.tg[0], voice = tg.voice_data;
	assert.deepEqual([out.sparkle, out.effects.reverb.glitter, out.effects.shimmer], [{ a: 1 }, 3, { depth: [1, 2] }]);
	assert.deepEqual([tg.volume, tg.glow, tg.pan, tg.filter.mode, tg.filter.shine], [200, 5, 'left', 'comb', 2]);
	assert.deepEqual([voice.aura, voice.ops[0].wave, voice.ops[0].myparam, voice.ops[0].level, voice.ops[1].halo], [{ x: 1 }, 'mywave', 4, 50, [1, 2]]);
	assert.equal(JSON.stringify(out).includes('"kept"'), false);
	assert.deepEqual(text(F.read(JSON.stringify(out), 'performance').value), out, 'and again');
	// what was changed since is the user's
	Object.assign(value.tg[0], { volume: 90, pan: 10 });
	value.tg[0].voice_data.ops[0].wave = 'W5';
	const later = text(value).tg[0];
	assert.deepEqual([later.volume, later.pan, later.voice_data.ops[0].wave, 'myparam' in later.voice_data.ops[0], later.glow], [90, 10, 'W5', false, 5]);
	// another voice: nothing of the one before
	const other = read().value;
	other.tg[0].voice_data = core.initVoice();
	assert.equal(JSON.stringify(text(other)).includes('mywave'), false);
	// a voice that cannot be read at all, and another synth's TG
	const bad = { format: 'minidexed', kind: 'tg', version: 1, voice_data: { ops: 'none' }, glow: 1 };
	assert.deepEqual(JSON.parse(F.text('tg', F.read(JSON.stringify(bad), 'tg').value)).voice_data, bad.voice_data);
	const pad = { ...bad, synth: 'pad', voice_data: undefined, core: { pad: { voice: 2 } } };
	assert.equal(JSON.parse(F.text('tg', F.read(JSON.stringify(pad), 'tg').value)).glow, 1);
	assert.equal(JSON.stringify(F.read(demoText, 'performance').value).includes('"kept"'), false, 'the demo: all understood');
});

test('a TG whose core is no table: the voice edited is written', () => {
	for (const core of [true, [], 'x']) {
		const r = Every.read(JSON.stringify({ format: 'minidexed', kind: 'tg', version: 1, synth: 'retro', core }), 'tg');
		r.value.voice_data.name = 'MY WORK';
		assert.equal(JSON.parse(Every.text('tg', r.value)).core.retro?.voice_data?.name, 'MY WORK');
	}
});

test('what the editor does not edit goes through it as it is: names with a dot, empty tables', () => {
	const scripts = { cclearn: { map: { 'tg1.cutoff': 74, n: 1 }, empty: {}, deep: { more: { 'a.b': [1, {}] } } } };
	const file = { format: 'minidexed', kind: 'performance', version: 1, name: 'X', gamepad: { 'pad1.x': 'a' }, scripts,
		tg: [{}, { synth: 'pad', core: { pad: { 'a.b': {}, voice: 2 } } }] };
	const s = createState(F.read(demoText, 'performance').value);
	setTree(s, '', F.read(JSON.stringify(file), 'performance').value);	// (as a pick does)
	const out = JSON.parse(F.text('performance', s.root));
	assert.deepEqual([out.scripts, out.gamepad, out.tg[1].core], [scripts, file.gamepad, file.tg[1].core]);
	s.begin('pick');
	setTree(s, '', F.read(demoText, 'performance').value);
	s.end();
	assert.equal('scripts' in JSON.parse(F.text('performance', s.root)), false);
	s.undo();
	assert.deepEqual(JSON.parse(F.text('performance', s.root)).scripts, scripts);
});

test('odd files: read, and written again', () => {
	const odd = more => F.read(JSON.stringify({ format: 'minidexed', kind: 'performance', version: 1, name: 'Odd', ...more }), 'performance');
	const again = value => JSON.parse(F.text('performance', value));
	// the names the edit has of its own
	for (const more of [{ more_tgs: 5 }, { kept: 'x' }, { kept: [1] }]) {
		const { value, warnings } = odd(more);
		assert.deepEqual([again(value).tg.length, warnings], [8, [`${Object.keys(more)[0]} (not a setting)`]]);
	}
	// a list where a group belongs, whose own functions are no settings
	const { value } = odd({ tg: [{ note_filter: [] }] });
	structuredClone(value);
	assert.equal(value.tg[0].note_filter.every, S.tg.get('note_filter.every').default);
	// a value where a group belongs: kept, unless something of the group was changed
	const bad = { effects: { compressor: 'on' }, midi_thru: 5, tg: [{ pitch_bend: 200 }] };
	const got = odd(bad);
	assert.deepEqual(got.warnings.filter(w => /compressor|midi_thru|pitch_bend/.test(w)).length, 3);
	const out = again(got.value);
	assert.deepEqual([out.effects.compressor, out.midi_thru, out.tg[0].pitch_bend], ['on', 5, 200]);
	put(got.value, 'effects.compressor.enabled', true);
	put(got.value, 'midi_thru.from', 'umidi1');
	got.value.tg[0].pitch_bend.range = 7;
	const later = again(got.value);
	assert.deepEqual([later.effects.compressor.enabled, later.midi_thru.from, later.tg[0].pitch_bend.range], [true, 'umidi1', 7]);
});

test('the Pi\'s export of the demo reads as the demo does', () => {
	const pi = F.read(V.demo, 'performance');
	const ours = F.read(demoText, 'performance');
	assert.deepEqual(pi.warnings, []);
	assert.deepEqual(ours.warnings, []);
	assert.deepEqual(pi.value, ours.value);
});

// an edit with a bit of everything: the extension, effects, the
// performance's own settings, what the editor carries but does not edit
function busyEdit() {
	const edit = F.read(demoText, 'performance').value;
	const op = edit.tg[1].voice_data.ops[2];
	Object.assign(op, { wave: 'noise', amount: 40, eg_shift: 24, amount_velocity: 3, tx81z: { mode: 'fixed', coarse: 8, fine: 2, range: 3 } });
	edit.tg[1].voice_data.ops[1].key_curve = 4;	// (an operator's whole extension)
	Object.assign(edit.tg[1].voice_data, { random_pitch: 5, pitch_eg_range: 2, pitch_eg_velocity: true });
	edit.tg[1].voice_data.ops[4].width = 9;		// (a parameter of no wave chosen: left out)
	edit.tg[2].voice_data.ops[0].tx81z = { mode: 'dx7', coarse: 4 };	// (the DX7's: left out)
	edit.tg[2].voice_data.ops[1].on = false;
	Object.assign(edit.tg[3], { channel: 'omni', pan: 10, mono: true, delay_ms: 12.5 });
	edit.tg[3].portamento.mode = 'full_time';
	edit.tempo = 96.5;
	edit.midi_thru.from = 'umidi1';
	edit.effects.reverb.size = 0.5;
	edit.effects.delay.time_left = 300;
	edit.mod = { routes: [{ from: 'mod_wheel', to: 'tg1.cutoff', amount: 0.5 }] };
	edit.scripts = { arp: { rate: 4 } };
	edit.name = 'Busy';
	return edit;
}

test('export, import, export: the same text', () => {
	for (const edit of [F.read(demoText, 'performance').value, busyEdit()]) {
		const first = F.text('performance', edit);
		const back = F.read(first, 'performance');
		assert.deepEqual(back.warnings, []);
		assert.equal(F.text('performance', back.value), first);
	}
	const edit = busyEdit();
	for (let t = 0; t < 8; t++) {
		const first = F.text('tg', edit.tg[t]);
		const back = F.read(first, 'tg');
		assert.deepEqual(back.warnings, []);
		assert.equal(F.text('tg', back.value), first);
	}
});

test('the TGs past the editor\'s: warned of if they play, and carried as they are', () => {
	const file = JSON.parse(demoText);
	const more = [{ channel: 3, voice_data: { name: 'NINTH', ops: [{ wave: 'W5' }, {}, {}, {}, {}, {}] }, detune: 4 }, {},
		{ channel: 'off', bank: 2, voice: 7 }, { channel: 'OMNI', pan: 10, bogus: 1 }];
	file.tg = [...file.tg, ...more];
	const { value, warnings, note } = F.read(JSON.stringify(file), 'performance');
	assert.deepEqual(warnings, []);
	assert.match(note, /TG 9, 12 are not shown/);
	assert.equal(value.tg.length, 8);
	// loaded over the demo and back, as a pick does; then out again
	const s = createState(F.read(demoText, 'performance').value);
	setTree(s, '', value);
	const out = F.text('performance', s.root), got = JSON.parse(out);
	assert.equal(got.tg.length, 12);
	assert.deepEqual(got.tg.slice(8), more);
	assert.equal(got.more_tgs, undefined);
	assert.equal(F.text('performance', F.read(out, 'performance').value), out);
	setTree(s, '', F.read(demoText, 'performance').value);
	assert.equal(JSON.parse(F.text('performance', s.root)).tg.length, 8);
	assert.equal(F.read(demoText, 'performance').note, '');
});

test('what a file holds, and leaves out', () => {
	const file = JSON.parse(F.text('performance', busyEdit()));
	assert.deepEqual(Object.keys(file).slice(0, 3), ['format', 'kind', 'version']);
	assert.equal(file.tg.length, 8);
	for (const tg of file.tg) {
		for (const k of ['bank', 'voice', 'ops', 'ops_on']) assert.equal(tg[k], undefined, k);
		assert.equal(typeof tg.voice_data, 'object');
	}
	const op = file.tg[1].voice_data.ops[2];
	assert.deepEqual([op.wave, op.amount, op.width, op.eg_shift, op.amount_velocity], ['noise', 40, 30, 24, 3]);
	assert.deepEqual(op.tx81z, { mode: 'fixed', coarse: 8, fine: 2, range: 3 });
	assert.equal(file.tg[1].voice_data.ops[1].key_curve, 4);
	const v = file.tg[1].voice_data;
	assert.deepEqual([v.random_pitch, v.pitch_eg_range, v.pitch_eg_velocity], [5, 2, true]);
	assert.equal(v.ops[4].width, undefined);
	assert.equal(file.tg[2].voice_data.ops[0].tx81z, undefined);
	assert.equal(file.tg[2].voice_data.ops[1].on, false);
	assert.deepEqual(file.mod, busyEdit().mod);
	assert.deepEqual(file.scripts, { arp: { rate: 4 } });
	assert.equal(file.tempo, 96.5);
});

test('files that are not, and values that are not valid', () => {
	assert.throws(() => F.read('{', 'performance'), /not JSON/);
	assert.throws(() => F.read('{"format": "other"}', 'performance'), /not a MiniDexed file/);
	assert.throws(() => F.read('{"format": "minidexed", "kind": "tg", "version": 1}', 'performance'), /a TG file, not a performance/);
	assert.throws(() => F.read('{"format": "minidexed", "kind": "performance", "version": 2}', 'performance'), /version 2/);
	const { value, warnings } = F.read(JSON.stringify({ format: 'minidexed', kind: 'performance', version: 1,
		tempo: 400, midi_thru: { from: 3, to: 'ttyS1' }, effects: { reverb: { size: 2, bogus: 1 }, nothing: { level: 1 } },
		tg: [{ pan: 'left' }, { voice_data: { algorithm: 129 } }] }), 'performance');
	assert.deepEqual(warnings, [
		'tg[1].pan', 'tg[1].voice_data: none: INIT VOICE',
		'tg[2].voice_data: algorithm: 129 is not valid', 'tg[2].voice_data: none: INIT VOICE',
		'midi_thru.from', 'tempo (kept to its range)',
		'effects.reverb.bogus: not an effect parameter, or not a value of it: ignored',
		'effects.nothing.level: not an effect parameter, or not a value of it: ignored',
	]);
	assert.equal(value.tempo, 300);
	assert.deepEqual(value.midi_thru, { from: '', to: 'ttyS1' });
	assert.equal(value.tg[0].pan, 64);
	assert.equal(value.tg[1].voice_data.name, 'INIT VOICE');
	assert.equal(value.effects.reverb.size, schema.sections.effects.get('reverb.size').max);
	assert.equal(value.effects.nothing, undefined);
});

test('the effects read as the Pi reads them, and every one written', () => {
	const { value, warnings } = F.read(JSON.stringify({ format: 'minidexed', kind: 'performance', version: 1,
		effects: { eq: { enabled: 1 }, reverb: { type: 1, enabled: 'on' }, delay: { enabled: 'off', time_left: -5 } } }), 'performance');
	assert.deepEqual(warnings.filter(w => w.startsWith('effects')), []);
	assert.deepEqual([value.effects.eq.enabled, value.effects.reverb.type, value.effects.reverb.enabled, value.effects.delay.enabled],
		[true, 'dattorro', true, false]);
	assert.equal(value.effects.delay.time_left, schema.sections.effects.get('delay.time_left').min);
	assert.deepEqual(F.read(JSON.stringify({ format: 'minidexed', kind: 'performance', version: 1,
		effects: { reverb: { type: true, enabled: 'yes' } } }), 'performance').warnings.filter(w => w.startsWith('effects')), [
		'effects.reverb.type: not an effect parameter, or not a value of it: ignored',
		'effects.reverb.enabled: not an effect parameter, or not a value of it: ignored']);
	const file = JSON.parse(F.text('performance', value));
	for (const f of schema.sections.effects.values())
		assert.notEqual(f.path.split('.').reduce((o, k) => o?.[k], file.effects), undefined, f.path);
});
