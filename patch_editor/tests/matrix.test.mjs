// The live page's Matrix tab (js/matrix.js): what a route can move, from a
// description; a route's range; its TGs as typed; a free number; a field of a
// table as a slider's state, undone as one step.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { freeRoute, matrixNames, part, routeRange, routeTargets, tgOf, tgText } from '../site/js/matrix.js';
import { createState } from '../site/js/state.js';

const Description = { mod: { sources: ['mod_wheel'], shapes: ['sine'] }, groups: [
	{ of: 'voice', name: 'op', count: 2, prefix: 'tg{tg}.op{n}.', rows: [
		{ path: 'level', kind: 'number', min: 0, max: 99 }, { path: 'wave', kind: 'string' },
		{ path: 'mode', kind: 'choice', choices: ['ratio', 'fixed'] }, { path: 'on', kind: 'bool' }] },
	{ of: 'tg', name: '', prefix: 'tg{tg}.', rows: [
		{ path: 'cutoff', kind: 'number', min: 0, max: 99 }, { path: 'mono', kind: 'bool', fixed: true }] },
	{ of: 'effects', name: 'delay', prefix: 'delay.', rows: [{ path: 'time', kind: 'real', min: 0, max: 1500, unit: 'ms' }] },
	{ of: 'mod', name: 'macro', count: 2, prefix: 'macro{n}', rows: [
		{ path: '', kind: 'number', min: 0, max: 127 }, { path: '.name', kind: 'string' }] },
	{ of: 'mod', name: 'route', count: 4, prefix: 'mod.route{n}', rows: [{ path: '', kind: 'route' }] },
	{ of: 'moved', name: '', prefix: 'tg{tg}.', rows: [{ path: 'pitch_bend', kind: 'real', min: -1, max: 1 }] },
	{ of: 'moved', name: 'route', count: 2, prefix: 'mod.route{n}.', rows: [{ path: 'depth', kind: 'real' }] },
] };

test('what a route can move', () => {
	const t = routeTargets(Description);
	assert.deepEqual([...t.keys()], ['op1.level', 'op1.mode', 'op1.on', 'op2.level', 'op2.mode', 'op2.on',
		'cutoff', 'delay.time', 'macro1', 'macro2', 'pitch_bend', 'mod.route1.depth', 'mod.route2.depth']);
	assert.deepEqual(t.get('op1.mode'), { min: 0, max: 1, step: 1, unit: undefined, perTg: true });
	assert.equal(t.get('delay.time').perTg, false);
	const range = target => routeRange(t, { target });
	assert.deepEqual([range('cutoff').tg, range('tg3.cutoff').tg, range('all.cutoff').max], [undefined, 3, 99]);
	assert.equal(range('delay.time').step, null);
	assert.equal(range('nothing'), undefined);
	assert.equal(routeRange(t, {}), undefined);
	// (a depth: as far as its route's target goes, each way)
	const others = { 1: { target: 'tg2.cutoff' }, 2: { target: 'mod.route2.depth' } };
	const depth = n => routeRange(t, { target: `mod.route${n}.depth` }, i => others[i]);
	assert.deepEqual([depth(1).min, depth(1).max, depth(1).perTg, depth(2), depth(3)], [-99, 99, false, undefined, undefined]);
	assert.deepEqual(matrixNames(Description), ['mod.', 'macro1', 'macro1.name', 'macro2', 'macro2.name']);
});

test('the TGs as they are typed', () => {
	for (const [text, tg] of [['', undefined], [' 2 ', 2], ['2, 3', [2, 3]], ['1 4', [1, 4]]]) assert.deepEqual(tgOf(text), tg);
	for (const text of ['x', '0', '1.5', '-1', '2,x']) assert.throws(() => tgOf(text), /not a TG/);
	assert.deepEqual([undefined, 2, [2, 3]].map(tgText), ['', '2', '2, 3']);
});

test('a free number', () => {
	const s = createState({ 'mod.route1': { source: 'lfo1' }, 'mod.route2': false, 'mod.route3': false }, { flat: true });
	assert.equal(freeRoute(s, 3), 2);
	s.put('mod.route2', {});
	s.put('mod.route3', {});
	assert.equal(freeRoute(s, 4), 0);	// (the fourth is not told yet)
});

test('a field of a table', () => {
	const s = createState({ 'mod.eg1': { rates: [1, 2, 3, 4], levels: [0, 0, 0, 0] } }, { flat: true });
	const first = s.get('mod.eg1'), heard = [];
	const p = part(s, 'mod.eg1', 'rates.2');
	p.watch(null, v => heard.push(v));
	assert.equal(p.get(), 3);
	p.begin('Rate 3');
	for (const v of [10, 20, 20, 30]) p.set(null, v);
	p.end();
	assert.deepEqual([s.get('mod.eg1').rates, first.rates], [[1, 2, 30, 4], [1, 2, 3, 4]]);
	s.undo();
	assert.deepEqual(heard, [10, 20, 30, 3]);
	assert.equal(s.canUndo(), false);
	s.put('mod.eg1', false);		// (taken out: a slider that is going hears nothing)
	p.stop();
	s.put('mod.eg1', { rates: [9, 9, 9, 9] });
	assert.equal(heard.length, 4);
	const c = part(s, 'mod.eg1', 'channel');
	c.set(null, 5);
	c.set(null, undefined);
	assert.equal(JSON.stringify(s.get('mod.eg1')), '{"rates":[9,9,9,9]}');
});
