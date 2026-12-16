// The widgets' logic, without a browser: the algorithms' graphs (from the
// engine's table) and the patch selector's setTree.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import createEngine from '../site/engine.mjs';
import { graph, place } from '../site/js/ui/algorithm.js';
import { setTree } from '../site/js/ui/patch.js';
import { createState } from '../site/js/state.js';

const M = await createEngine();
const alg = n => graph([0, 1, 2, 3, 4, 5].map(o => M._ed_algorithm_flags(n - 1, o)));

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
