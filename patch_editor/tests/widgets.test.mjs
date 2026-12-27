// The widgets' logic, without a browser: the algorithms' graphs (from the
// engine's table), the patch selector's setTree, and the library (what is
// kept when a pick replaces it).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import createEngine from '../site/engine.mjs';
import { graph, place } from '../site/js/core/algorithm.js';
import { setTree } from '../site/js/ui/patch.js';
import { createList, labelFor, pasteInto, unison } from '../site/js/library.js';
import { equal } from '../site/js/util.js';
import { createState } from '../site/js/state.js';

import { overGap } from '../site/js/ui/slider.js';

const M = await createEngine();
const alg = n => graph([0, 1, 2, 3, 4, 5].map(o => M._ed_algorithm_flags(n - 1, o)));

test('a tempo is not set, or 20 and up (the Pi plays no slower)', () => {
	assert.deepEqual([0, 0.1, 9.9, 10, 19.9, 20, 300].map(n => overGap(n, 20)), [0, 0, 0, 20, 20, 20, 300]);
	assert.equal(overGap(0.1, 20, 1), 20);		// a step up from "not set"
	assert.equal(overGap(19.9, 20, -1), 0);		// and one down from 20
	assert.equal(overGap(5, undefined), 5);
});

test('the algorithms are the DX7\'s', () => {
	// the carriers of each, 1 to 32, as the DX7's chart has them
	const carriers = [2, 2, 2, 2, 3, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 3, 3, 4, 4, 4, 5, 5, 3, 3, 3, 4, 4, 5, 6];
	carriers.forEach((n, i) => assert.equal(alg(i + 1).carriers.length, n, `algorithm ${i + 1}`));
	assert.deepEqual(alg(1), { carriers: [1, 3], links: [[6, 5], [5, 4], [4, 3], [2, 1]], feedback: [6, 6] });
	assert.deepEqual(alg(4).feedback, [4, 6]);		// the loop over three
	assert.deepEqual(alg(6).feedback, [5, 6]);
	assert.deepEqual(alg(22).links.filter(([m]) => m === 6).map(([, t]) => t).sort(), [3, 4, 5]);
	// every operator plays: a carrier, or a modulator of one that does
	for (let n = 1; n <= 32; n++) {
		const g = alg(n);
		for (let op = 1; op <= 6; op++)
			assert.ok(g.carriers.includes(op) || g.links.some(([m]) => m === op), `algorithm ${n}: OP${op}`);
	}
});

test('an algorithm\'s operators are placed apart, modulators over their targets', () => {
	for (let n = 1; n <= 32; n++) {
		const g = alg(n), at = place(g);
		const spots = Object.values(at).map(p => `${p.x},${p.y}`);
		assert.equal(new Set(spots).size, 6, `algorithm ${n}: two in one place`);
		for (const [m, t] of g.links) assert.ok(at[m].y > at[t].y, `algorithm ${n}: OP${m} over OP${t}`);
		for (const c of g.carriers) assert.equal(at[c].y, 0, `algorithm ${n}: OP${c} on the bottom row`);
	}
});

test('a voice put in place is one undo step, and what it lacks goes', () => {
	const s = createState({ tg: [{ voice_data: { name: 'A', ops: [{ level: 99, wave: 'W5' }] } }] });
	const heard = [];
	s.watch('tg.0.voice_data.ops.0.level', v => heard.push(v));
	s.begin('voice');
	setTree(s, 'tg.0.voice_data', { name: 'B', ops: [{ level: 50 }] });
	s.end();
	assert.equal(s.get('tg.0.voice_data.name'), 'B');
	assert.equal(s.get('tg.0.voice_data.ops.0.wave'), undefined);
	assert.deepEqual(heard, [50]);
	assert.equal(s.history().length, 1);
	s.undo();
	assert.equal(s.get('tg.0.voice_data.ops.0.wave'), 'W5');
	assert.equal(s.get('tg.0.voice_data.ops.0.level'), 99);
});

test('the whole edit is put in place as one step', () => {
	const s = createState({ name: 'A', tempo: 0, tg: [{ volume: 100 }] });
	s.begin('performance');
	setTree(s, '', { name: 'B', tg: [{ volume: 80, pan: 10 }] });
	s.end();
	assert.deepEqual(JSON.parse(JSON.stringify(s.root)), { name: 'B', tg: [{ volume: 80, pan: 10 }] });
	assert.equal(s.history().length, 1);
	s.undo();
	assert.ok(equal(s.root, { name: 'A', tempo: 0, tg: [{ volume: 100 }] }));
	s.begin('performance');
	setTree(s, '', { name: 'C', mod: { routes: [{ to: 'x' }] } });	// (lists stay lists)
	s.end();
	assert.deepEqual(JSON.parse(JSON.stringify(s.root.mod)), { routes: [{ to: 'x' }] });
	s.undo();
	assert.equal(s.root.mod, undefined);
});

test('a table in place of a name, and lists of other lengths, leave nothing of what was there', () => {
	const edits = [
		{ response: { velocity: 'linear' } },
		{ response: { velocity: [0, 64, 127] } },
		{ response: { velocity: [0, 127] } },
		{ response: { velocity: { 1: [0, 0], 2: [127, 90], interp: 'cubic' } }, mod: { routes: [{ from: 'x', to: 'y' }] } },
		{ mod: { routes: [{ from: 'mod_wheel', to: 'tg1.cutoff', amount: 0.5 }, { from: 'x', to: 'y' }, { from: 'z' }] }, scripts: { arp: { on: true } } },
		{},
	];
	for (const a of edits) for (const b of edits) {
		const s = createState(structuredClone(a)), what = `${JSON.stringify(b)} over ${JSON.stringify(a)}`;
		s.begin('load');
		setTree(s, '', b);
		s.end();
		assert.deepEqual(JSON.parse(JSON.stringify(s.root)), b, what);
		s.undo();
		assert.deepEqual(JSON.parse(JSON.stringify(s.root)), a, `undone: ${what}`);
		if (a !== b) { s.redo(); assert.deepEqual(JSON.parse(JSON.stringify(s.root)), b, `redone: ${what}`); }
	}
	const s = createState({}), mod = edits[4].mod;		// (a copy, not shared)
	setTree(s, 'mod', mod);
	s.set('mod.routes.0.amount', 1);
	assert.equal(mod.routes[0].amount, 0.5);
});

test('a thing kept is labelled once, and kept once', () => {
	assert.equal(labelFor('BRASS   1 ', new Set(['E.PIANO 1'])), 'BRASS   1');
	assert.equal(labelFor('BRASS   1', new Set(['BRASS   1'])), 'BRASS   1 (edited)');
	assert.equal(labelFor('X', new Set(['X', 'X (edited)'])), 'X (edited 2)');
	assert.equal(labelFor('  ', new Set()), 'Untitled');

	const bank = [{ name: 'BRASS   1', algorithm: 22 }, { name: 'E.PIANO 1', algorithm: 5 }];
	const l = createList([], { names: () => bank.map(v => v.name) });
	let changes = 0;
	l.watch(() => changes++);
	assert.equal(l.keep(bank[0], bank[0].name, bank), null);	// (a bank has it)
	const edited = { name: 'BRASS   1', algorithm: 21, ops: [{ wave: undefined }] };
	assert.equal(l.label(edited, edited.name), 'BRASS   1 (edited)');
	const e = l.keep(edited, edited.name, bank);
	assert.equal(e.label, 'BRASS   1 (edited)');
	edited.algorithm = 1;				// (a copy kept)
	assert.equal(e.value.algorithm, 21);
	assert.equal(l.keep({ name: 'BRASS   1', algorithm: 21 }, 'BRASS   1', bank), null);	// (kept already)
	assert.equal(l.keep(edited, edited.name, bank).label, 'BRASS   1 (edited 2)');
	assert.equal(l.keep({ name: 'MINE' }, 'MINE', bank).label, 'MINE');
	assert.equal(l.find({ name: 'MINE' }), 2);
	assert.equal(l.add({ name: 'MINE' }, 'MINE'), l.entries[2]);	// (the equal one)
	l.remove(0);
	assert.deepEqual(l.entries.map(e => e.label), ['BRASS   1 (edited 2)', 'MINE']);
	assert.equal(changes, 4);
	assert.deepEqual(createList(JSON.parse(JSON.stringify(l))).entries, l.entries);
});

test('reading a path makes nothing on the way', () => {
	const s = createState({ ops: [{}] });
	assert.equal(s.get('ops.0.tx81z.mode'), undefined);
	assert.equal(s.get('ops.0.level.x'), undefined);
	assert.deepEqual(s.root, { ops: [{}] });
});

test('pasteInto: the copy, with the MIDI channel of the TG pasted over', () => {
	const copied = { channel: 1, volume: 90, voice_data: { name: 'BRASS 1' } };
	const into = { channel: 2, volume: 100, voice_data: { name: 'E.PIANO 1' } };
	assert.deepEqual(pasteInto(copied, into), { channel: 2, volume: 90, voice_data: { name: 'BRASS 1' } });
	assert.deepEqual(pasteInto(copied, { voice_data: {} }), { volume: 90, voice_data: { name: 'BRASS 1' } });
	assert.deepEqual(pasteInto({ volume: 80 }, into).voice_data, { name: 'E.PIANO 1' });	// no voice: into's kept
	const got = pasteInto(copied, into);
	got.voice_data.name = 'X';
	assert.equal(copied.voice_data.name, 'BRASS 1');	// a copy, not shared
});

test('unison: copies, detuned evenly across the range, no two the same', () => {
	const tg = { channel: 2, detune: 30, voice_data: { name: 'BRASS 1', ops: [{ level: 99 }] } };
	// a start at the top of the first step, no shuffle (each swap with
	// itself): from -9 in steps of 3
	const copies = unison(tg, 8, 12, () => 0.999999);
	assert.deepEqual(copies.map(c => c.detune), [-9, -6, -3, 0, 3, 6, 9, 12]);
	assert.deepEqual(unison(tg, 8, 12, () => 0).map(c => c.detune).sort((a, b) => a - b), [-12, -9, -6, -3, 0, 3, 6, 9]);
	for (let k = 0; k < 50; k++) {
		const d = unison(tg, 8).map(c => c.detune);
		assert.equal(new Set(d).size, 8, `distinct: ${d}`);
		assert.ok(d.every(x => Number.isInteger(x) && x >= -7 && x <= 7), `in range (the default, 7 cents): ${d}`);
		assert.ok(Math.max(...d) - Math.min(...d) >= 11, `spread: ${d}`);
	}
	for (const c of unison(tg, 3)) assert.deepEqual({ ...c, detune: 30 }, tg);
	copies[0].voice_data.ops[0].level = 1;
	assert.equal(tg.voice_data.ops[0].level, 99, 'copies, not the same objects');
});
