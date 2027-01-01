// The site's modules that need no browser: what typed text means
// (js/ui/expr.js), and the state with its undo (js/state.js).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { parse, shownBy } from '../site/js/ui/expr.js';
import { Formats, rowText } from '../site/js/ui/formats.js';
import { createState, scope } from '../site/js/state.js';

test('typed values', () => {
	const cases = [
		['64', 10, '', 64], ['-12', 10, '', -12], ['64-12', 0, '', 52],
		['+5', 10, '', 15], ['*2', 10, '', 20], ['/4', 10, '', 2.5],
		['(1+2)*3', 0, '', 9], ['2*-3', 0, '', -6], [' 7 ', 0, '', 7],
		['.5', 0, '', 0.5], ['2.5k', 0, 'Hz', 2500], ['2 kHz', 0, 'Hz', 2000],
		['375 ms', 0, 'ms', 375], ['1e3', 0, '', 1000], ['10-2-3', 0, '', 5],
		['8/2/2', 0, '', 2],
	];
	for (const [text, current, unit, want] of cases)
		assert.equal(parse(text, current, unit), want, text);
});

test('a share shown in per cent is typed so', () => {
	const typed = (text, now, shown, most) => {
		const by = shownBy(shown, most);
		return parse(text, now * by, by > 1 ? '%' : '') / by;
	};
	assert.equal(typed('60', 0, '0%', 4), 0.6);
	assert.equal(typed('30%', 0.5, '50%', 0.95), 0.3);
	assert.equal(typed('+5', 0.5, '50%', 0.95), 0.55);
	assert.equal(typed('60', 50, '50%', 100), 60);		// (kept in per cent)
	assert.equal(typed('0.5', 1, '1.0', 2), 0.5);
	assert.equal(typed('2', 1, undefined, 4), 2);
});

test('what is shown in ms, in Hz or as a note is typed so', () => {
	const time = rowText({ scale: 'time', min: 0, max: 99 }), pitch = rowText({ scale: 'pitch', min: 0, max: 135, most: 'Open' });
	const note = rowText({ scale: 'note', min: 0, max: 127 });
	const near = (a, b) => assert.ok(Math.abs(a - b) < 1, `${a}, not ${b}`);
	for (let v = 0; v <= 99; v++) near(time.typed(time(v), 50), v);
	for (let v = 0; v < 135; v++) near(pitch.typed(pitch(v), 50), v);
	for (let v = 0; v <= 127; v++) assert.equal(note.typed(note(v), 0), v);
	assert.equal(time(Math.round(time.typed('200', 63))), '201 ms');
	assert.equal(time.typed('1.5 s', 0), time.typed('1500', 0));
	near(pitch.typed('2 kHz', 0), pitch.typed('2000 Hz', 0));
	near(pitch.typed('*2', 69), 81);
	assert.equal(note.typed('72', 0), 72);
	assert.equal(note.typed('+12', 60), 72);
	assert.equal(Formats.note.typed('c#4', 0), 73);
	for (const f of [time, pitch, note]) assert.throws(() => f.typed('what', 50));
});

test('typed values that mean nothing are refused', () => {
	for (const text of ['', 'abc', '2+', '(1', '1)', '1/0', 'alert(1)', '2 3', 'k'])
		assert.throws(() => parse(text, 0, ''), Error, text);
});

test('the state: set, undo, redo, gestures', () => {
	const s = createState({ a: { b: 1 }, c: 2 });
	const heard = [];
	s.watch('a.b', v => heard.push(v));
	s.set('a.b', 5);
	s.set('c', 3);
	assert.deepEqual(s.root, { a: { b: 5 }, c: 3 });
	s.undo();
	assert.equal(s.get('c'), 2);
	s.undo();
	assert.equal(s.get('a.b'), 1);
	assert.equal(s.canUndo(), false);
	s.redo();
	assert.equal(s.get('a.b'), 5);
	assert.deepEqual(heard, [5, 1, 5]);

	// a gesture: one step, the first old value and the last new one
	s.begin('drag');
	for (let v = 6; v <= 20; v++) s.set('a.b', v);
	s.end();
	assert.equal(s.history().at(-1).changes.length, 1);
	assert.deepEqual(s.history().at(-1).changes[0], { path: 'a.b', old: 5, value: 20 });
	s.undo();
	assert.equal(s.get('a.b'), 5);

	// a new change ends what can be redone; one that changes nothing is
	// no step
	s.set('c', 9);
	assert.equal(s.canRedo(), false);
	const n = s.history().length;
	s.set('c', 9);
	s.begin(); s.set('c', 10); s.set('c', 9); s.end();
	assert.equal(s.history().length, n);
});

test('a control that is taken away: it hears nothing more, and a step it has open ends', () => {
	const s = createState({ a: 1 }), on = scope(s), heard = [];
	on.watch('a', v => heard.push(v));
	on.set('a', 2);
	on.begin('drag');
	on.set('a', 3);
	on.stop();
	assert.deepEqual([s.open(), s.canUndo()], [false, true]);
	on.set('a', 9);
	on.begin('again');
	on.end();
	s.set('a', 4);
	assert.deepEqual([heard, s.get('a'), s.open()], [[2, 3], 4, false]);
	s.begin('another');		// (whose end is not its own)
	on.end();
	assert.equal(s.open(), true);
});

test('undo and redo wait for the end of a step still open', () => {
	const s = createState({ a: 0, b: 0 });
	s.set('a', 1);
	s.begin('a run of keys');
	s.set('b', 5);
	assert.equal(s.undo(), null);
	assert.deepEqual(s.root, { a: 1, b: 5 });
	s.end();
	s.undo();
	assert.deepEqual(s.root, { a: 1, b: 0 });
	s.begin('a drag');
	assert.equal(s.redo(), null);
	s.end();
	s.redo();
	assert.deepEqual(s.root, { a: 1, b: 5 });
});

test('the state keeps 1000 steps', () => {
	const s = createState({ x: 0 });
	for (let i = 1; i <= 1100; i++) s.set('x', i);
	assert.equal(s.history().length, 1000);
	for (let i = 0; i < 1000; i++) s.undo();
	assert.equal(s.get('x'), 100);
});
