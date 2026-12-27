// The edit kept by the browser (js/saving.js), its local storage faked: a moment after a change, or as the page
// goes; not while a step is open; one page at a time; storage that is full; and what was kept, damaged.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createState } from '../site/js/state.js';
import { checked, keeper } from '../site/js/saving.js';

const wait = ms => new Promise(r => setTimeout(r, ms));
const Key = 'edit', delay = 10;
function browser() {
	const items = new Map();
	return { items, full: false, getItem: k => items.get(k) ?? null,
		setItem(k, v) { if (this.full) throw Object.assign(new Error('no room'), { name: 'QuotaExceededError' }); items.set(k, v); } };
}
// a page: its state, what it said
function page(storage, root = { pan: 0, voice: 'A' }) {
	const p = { shown: null, told: [] };
	p.keeping = keeper({ key: Key, version: 1, contents: () => ({ edit: p.state.root }), open: () => p.state.open(),
		show: why => { p.shown = why; }, tell: text => p.told.push(text), storage: () => storage, delay });
	p.state = createState(p.keeping.read()?.edit ?? structuredClone(root));
	p.state.watch('*', p.keeping.later);
	return p;
}
const kept = storage => JSON.parse(storage.getItem(Key))?.edit;

test('a moment after a change; at once as the page goes; never after a reset', async () => {
	const storage = browser(), p = page(storage);
	p.state.set('pan', 1);
	assert.equal(storage.getItem(Key), null);
	await wait(3 * delay);
	assert.equal(kept(storage).pan, 1);
	p.state.set('pan', 2);
	p.keeping.flush();
	assert.equal(kept(storage).pan, 2);
	assert.equal(page(storage).state.get('pan'), 2);
	p.state.set('pan', 3);
	p.keeping.stop();
	p.keeping.flush();
	await wait(3 * delay);
	assert.equal(kept(storage).pan, 2);
});

test('a step that is open is not kept until it ends (the library looked through)', async () => {
	const storage = browser(), p = page(storage);
	p.state.set('pan', 1);
	p.keeping.flush();
	p.state.begin('library');
	p.state.set('voice', 'B');
	await wait(3 * delay);
	p.keeping.flush();
	assert.deepEqual(kept(storage), { pan: 1, voice: 'A' });
	p.state.end();
	await wait(3 * delay);
	assert.equal(kept(storage).voice, 'B');
});

test('two pages: the first stops once the other has kept something, and says so', async () => {
	const storage = browser(), a = page(storage), b = page(storage);
	a.state.set('pan', 1);
	await wait(3 * delay);
	assert.equal(a.shown, null);
	const c = page(storage);
	c.state.set('voice', 'mine');
	c.keeping.flush();
	a.state.set('pan', 9);			// (told of it by no one: it looks)
	a.keeping.flush();
	a.state.set('pan', 10);
	a.keeping.flush();
	assert.deepEqual(kept(storage), { pan: 1, voice: 'mine' });
	assert.match(a.shown, /another page/);
	assert.equal(a.told.length, 1);		// (once)
	b.keeping.taken();			// (told by the browser: shown at once, said when something changes)
	assert.match(b.shown, /another page/);
	assert.equal(b.told.length, 0);
	b.state.set('pan', 5);
	b.keeping.flush();
	assert.deepEqual([kept(storage).pan, b.told.length], [1, 1]);
	assert.equal(c.shown, null);
});

test('storage that is full: said once, and until there is room', () => {
	const storage = browser(), p = page(storage);
	storage.full = true;
	for (const pan of [1, 2]) { p.state.set('pan', pan); p.keeping.flush(); }
	assert.match(p.shown, /likely full/);
	assert.equal(p.told.length, 1);
	storage.full = false;
	p.state.set('pan', 3);
	p.keeping.flush();
	assert.deepEqual([p.shown, kept(storage).pan], [null, 3]);
});

test('what was kept, damaged: put aside, and the rest used', () => {
	const storage = browser();
	storage.setItem(Key, '{"version":1,"edit":{"pa');
	const p = page(storage);
	assert.deepEqual([p.state.get('pan'), p.told.length], [0, 1]);
	assert.equal(storage.getItem(`${Key}-damaged`), '{"version":1,"edit":{"pa');

	const voice = { name: 'A', ops: [] }, tg = { pan: 5, voice_data: voice }, edit = { name: 'P', tg: [tg, tg] };
	const good = { edit, kept: [{ label: 'A', value: voice }], perfs: [{ label: 'P', value: edit }], banks: [{ name: 'B', voices: [voice] }] };
	assert.deepEqual(checked(good, 2), { ...good, synths: {}, damaged: false });
	assert.deepEqual(checked(null, 2), { edit: undefined, kept: [], perfs: undefined, banks: [], synths: {}, damaged: false });
	assert.equal(checked({ edit }, 2).damaged, false);
	for (const bad of [undefined, {}, { tg: [tg] }, { tg: [tg, null] }, { tg: [tg, { pan: 1 }] }]) {
		const got = checked({ ...good, edit: bad }, 2);
		assert.deepEqual([got.edit, got.damaged, got.kept], [undefined, true, good.kept]);
	}
	const some = checked({ ...good, kept: [null, ...good.kept, { label: 'x' }], banks: [{ name: 'x' }, { name: 'y', voices: [null] }], perfs: 5 }, 2);
	assert.deepEqual([some.edit, some.kept, some.banks, some.perfs, some.damaged], [edit, good.kept, [], [], true]);
	assert.equal(checked(good, 2, { readTG: t => ({ ...t, pan: 6 }) }).edit.tg[1].pan, 6);
});
