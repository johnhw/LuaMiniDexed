// The synth asked over MIDI (js/remote.js, topi.js's connect), with the Pi
// faked: a small one, that has a few values. What is asked and answered, one
// lost asked for again, a watch kept up, told and ended, a Pi that is too old,
// one that goes; the parameters by name, and what a slider is made of. (With
// the real one, in QEMU: tests/run-remote.sh.)

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fnv1a, pack, piProtocol } from '../site/js/topi.js';
import { connectSynth, parameters, sliderSpec } from '../site/js/remote.js';
import { createState } from '../site/js/state.js';

const sysex = JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')).sysex;
const Pi = piProtocol(sysex);
const Header = sysex.header, C = sysex.commands, St = sysex.status;
const num = (v, k) => Array.from({ length: k }, (_, i) => Math.floor(v / 128 ** i) % 128);

const Description = { format: 'minidexed', kind: 'description', version: 1, core: { name: 'sid', label: 'Quad SID' }, tgs: 2,
	groups: [
		{ of: 'voice', name: 'osc', label: 'Osc {n}', count: 3, prefix: 'tg{tg}.voice.osc{n}.',
			rows: [{ path: 'level', kind: 'number', default: [15, 0, 0], min: 0, max: 15, label: 'Level' }] },
		{ of: 'effects', name: 'reverb', label: 'Reverb', prefix: 'reverb.', rows: [{ path: 'size', kind: 'real', default: 0.7, min: 0, max: 1 }] },
	], lists: {} };

// A Pi at the other end of Web MIDI: values, and what lose(message) is true of
// is lost
function fakePi({ old = false } = {}) {
	const pi = { values: { 'tg1.volume': 100, 'tg1.voice_name': 'Bäss 音' }, asked: [], lose: () => false, watch: null, silent: false, all: false };
	const listeners = new Set();
	const say = bytes => queueMicrotask(() => { for (const fn of listeners) fn({ data: Uint8Array.from(bytes) }); });
	const reply = (command, status, seq = 0) => say([...Header, C.reply, command, status, ...num(seq, 2), 0xF7]);
	const ascii = x => JSON.stringify(x).replace(/[\u0080-￿]/g, c => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`);
	const answer = (n, x) => say([...Header, C.send, C.ask, ...num(n, 2), ...[...ascii(x)].map(c => c.charCodeAt(0)), 0xF7]);
	pi.tell = (values, page) => { if (pi.watch) answer(pi.watch.number, { values, page }); };
	let text = null;
	const output = { name: 'MiniDexed', send(m) {
		m = [...m];
		assert.ok(m.slice(1, -1).every(b => b < 0x80), 'seven bits');
		if (pi.silent || pi.lose(m)) return;
		if (m[4] === C.get) {
			if (old && m[5] !== 0) return reply(C.get, St.bad_message);
			const what = m[5] === 1 ? Description : m[5] === 2 ? { bank: m[6] + 128 * m[7] + 16384 * m[8], voices: ['A'] } : {};
			text = new TextEncoder().encode(JSON.stringify(what));
			say([...Header, C.send, C.get, ...num(text.length, 3), ...num(fnv1a(text), 5), 0xF7]);
		} else if (m[4] === C.read) {
			const seq = m[5] + 128 * m[6];
			say([...Header, C.send, C.read, m[5], m[6], ...pack(text.subarray(256 * seq, 256 * (seq + 1))), 0xF7]);
		} else if (m[4] === C.ask) {
			const n = m[5] + 128 * m[6], what = JSON.parse(String.fromCharCode(...m.slice(7, -1)));
			pi.asked.push(what);
			if (what.watch) {
				// (as remote.lua: in the same words, the same watch goes on; else all it names is told)
				const words = JSON.stringify(what), renewed = pi.watch?.words === words;
				pi.watch = what.watch.length ? { number: n, names: what.watch, words } : null;
				answer(n, { watching: what.watch.length });
				const now = Object.entries(pi.values).filter(([k]) => what.watch.some(w => k.startsWith(w)));
				if (pi.all && !renewed && now.length) setTimeout(() => answer(n, { values: Object.fromEntries(now) }));
				return;
			}
			const names = what.get ?? what.set?.filter((_, i) => i % 2 === 0);
			if (!names) return answer(n, { error: 'not a request' });
			if (names.includes('busy')) return reply(C.ask, St.busy, n);
			for (let i = 0; what.set && i < what.set.length; i += 2) pi.values[what.set[i]] = what.set[i + 1];
			answer(n, { values: Object.fromEntries(names.filter(x => x in pi.values).map(x => [x, pi.values[x]])) });
		}
	} };
	const input = { addEventListener: (_, fn) => listeners.add(fn), removeEventListener: (_, fn) => listeners.delete(fn) };
	pi.request = async () => ({ outputs: new Map([[1, output]]), inputs: new Map([[1, input]]) });
	pi.listeners = listeners;
	return pi;
}
async function connected(pi, opts) {
	const sender = Pi.createSender({ request: pi.request, timeout: 200, endTimeout: 200 });
	await sender.open();
	return connectSynth(Pi, sender, 'MiniDexed', { timeout: 30, ...opts });
}
const wait = ms => new Promise(r => setTimeout(r, ms));

test('what it has, a bank, values asked for and set', async () => {
	const pi = fakePi();
	const synth = await connected(pi);
	assert.deepEqual(synth.description, Description);
	assert.equal((await synth.bank(300)).bank, 300);
	assert.deepEqual(await synth.get(['tg1.volume', 'tg1.voice_name']), { values: { 'tg1.volume': 100, 'tg1.voice_name': 'Bäss 音' } });
	assert.deepEqual((await synth.set(['tg1.volume', 90, 'tg1.voice_name', 'Größe'])).values, { 'tg1.volume': 90, 'tg1.voice_name': 'Größe' });
	assert.equal(pi.values['tg1.voice_name'], 'Größe');
	await assert.rejects(synth.set(['busy', 1]), e => e.status === St.busy);
	// several at once: each its own answer
	const all = await Promise.all([synth.get(['tg1.volume']), synth.get(['tg1.voice_name']), synth.bank(2)]);
	assert.deepEqual([all[0].values['tg1.volume'], all[1].values['tg1.voice_name'], all[2].bank], [90, 'Größe', 2]);
	// two texts at once: the Pi keeps one to be read, so one after the other
	assert.deepEqual((await Promise.all([synth.bank(1), synth.bank(2), synth.bank(300)])).map(b => b.bank), [1, 2, 300]);
	await synth.close();
	assert.equal(pi.listeners.size, 0);
});

test('the description is read again only if it is another', async () => {
	const pi = fakePi();
	const kept = {};
	let reads = 0;
	pi.lose = m => { reads += m[4] === C.read; return false; };
	await (await connected(pi, { kept })).close();
	assert.ok(reads > 0);
	reads = 0;
	const synth = await connected(pi, { kept });
	assert.deepEqual([reads, synth.description], [0, Description]);
	kept.hash ^= 1;
	await connected(pi, { kept });
	assert.ok(reads > 0);
});

test('one lost is asked again; a Pi that is silent, or too old', async () => {
	const pi = fakePi();
	const synth = await connected(pi);
	let lost = 1;
	pi.lose = m => m[4] === C.ask && lost-- > 0;
	assert.equal((await synth.get(['tg1.volume'])).values['tg1.volume'], 100);
	pi.silent = true;
	await assert.rejects(synth.get(['tg1.volume']), /no answer/);
	await assert.rejects(connected(fakePi({ old: true })), /1\.6 or older/);
});

test('a watch: told, asked for again, another in its place, ended, lost', async () => {
	const pi = fakePi();
	const synth = await connected(pi, { renew: 40 });
	const heard = [];
	await synth.watch(['tg1.'], a => heard.push(a.values));
	pi.tell({ 'tg1.volume': 1 });
	await wait(100);
	pi.tell({ 'tg1.volume': 2 });		// (with the number of a later asking)
	await wait(5);
	assert.deepEqual(heard, [{ 'tg1.volume': 1 }, { 'tg1.volume': 2 }]);
	assert.ok(pi.asked.filter(x => x.watch).length >= 3, 'asked again');
	assert.ok(pi.asked.every(x => !x.watch || (x.text === true && x.seconds * 1000 > 2 * 40)));
	pi.tell({ 'tg1.volume': 9 }, 7);		// (another page's, that has the same number)
	pi.tell({ 'tg1.volume': 3 }, pi.asked.at(-1).page);
	await wait(5);
	assert.deepEqual(heard.splice(2), [{ 'tg1.volume': 3 }], 'its own alone');
	assert.ok(pi.asked.every(x => x.page === pi.asked[0].page), 'each request says whose it is');
	const other = [];
	await synth.watch(['tg2.'], a => other.push(a.values));
	pi.tell({ 'tg2.volume': 3 });
	await wait(5);
	assert.deepEqual([heard.length, other.length], [2, 1]);
	let why = null;
	synth.onLost = e => { why = e; };
	pi.silent = true;
	await wait(200);
	assert.match(why.message, /no answer/);
	pi.silent = false;
	await synth.watch(['tg1.'], () => {});
	await synth.close();
	assert.equal(pi.watch, null);
});

test('a page made again while the old one\'s watch lasts is told every value', async t => {
	const pi = fakePi();
	t.after(() => { pi.silent = true; });		// (what still renews then ends)
	pi.all = true;
	const names = ['tg1.'];
	for (const page of ['first', 'reloaded']) {
		const synth = await connected(pi, { renew: 40 });	// (not closed: the page was just gone)
		const heard = {};
		await synth.watch(names, a => Object.assign(heard, a.values));
		await wait(5);
		assert.equal(heard['tg1.volume'], 100, page);
		// the same tab shown again
		delete heard['tg1.volume'];
		await synth.watch(names, a => Object.assign(heard, a.values));
		await wait(5);
		assert.equal(heard['tg1.volume'], 100, `${page}, again`);
		delete heard['tg1.volume'];
		await wait(100);
		assert.equal(heard['tg1.volume'], undefined, 'renewed: told nothing again');
		pi.silent = true;		// (its page is gone: it renews no more)
		await wait(150);
		pi.silent = false;
	}
});

test('the parameters by name', () => {
	const groups = parameters(Description, 2);
	assert.deepEqual(groups.map(g => [g.label, g.n, g.rows[0].name, g.rows[0].default]), [
		['Osc 1', 1, 'tg2.voice.osc1.level', 15], ['Osc 2', 2, 'tg2.voice.osc2.level', 0],
		['Osc 3', 3, 'tg2.voice.osc3.level', 0], ['Reverb', 0, 'reverb.size', 0.7]]);
});

test('several synths: a TG has the groups of the one it plays', () => {
	const row = [{ path: 'x', kind: 'bool' }];
	const several = { core: { name: 'dexed' }, synths: [{ name: 'dexed' }, { name: 'pad' }], tgs: 2, groups: [
		{ of: 'voice', name: 'a', label: 'A', prefix: 'tg{tg}.voice.', rows: row, synth: 'dexed' },
		{ of: 'voice', name: 'b', label: 'B', prefix: 'tg{tg}.voice.', rows: row, synth: 'pad' },
		{ of: 'tg', name: '', label: 'TG', prefix: 'tg{tg}.', rows: row }] };
	assert.deepEqual(parameters(several, 1).map(g => g.label), ['A', 'TG']);
	assert.deepEqual(parameters(several, 2, 'pad').map(g => g.label), ['B', 'TG']);
});

test('what a slider is made of', () => {
	const spec = (row, lists = {}) => sliderSpec({ name: 'x', label: 'X', ...row }, lists);
	assert.equal(spec({ kind: 'number', min: 0, max: 9 }).step, 1);
	assert.equal(spec({ kind: 'real', min: 0, max: 1 }).step, 0.01);
	assert.equal(spec({ kind: 'real', min: 0, max: 1, step: 0.05 }).step, 0.05);
	assert.ok(spec({ kind: 'real', min: 20, max: 20000, log: true }).step > 1);
	assert.deepEqual(spec({ kind: 'choice', choices: [96, 48] }).values, [96, 48]);
	assert.deepEqual(spec({ kind: 'bool' }).values, [false, true]);
	assert.deepEqual(spec({ kind: 'string', list: 'fonts' }, { fonts: ['', 'a.sf2'] }).choices, ['-', 'a.sf2']);
	assert.equal(spec({ kind: 'string', size: 10 }), null);
});

test('a flat state, and what comes from elsewhere', () => {
	const s = createState({}, { flat: true });
	s.put('tg1.voice', 5);
	s.put('tg1.voice.lfo.speed', 30);
	assert.deepEqual([s.get('tg1.voice'), s.get('tg1.voice.lfo.speed'), s.canUndo()], [5, 30, false]);
	s.set('tg1.voice.lfo.speed', 40);
	s.put('tg1.voice', 6);
	s.undo();
	assert.deepEqual([s.get('tg1.voice'), s.get('tg1.voice.lfo.speed')], [6, 30]);
	s.forget();
	assert.equal(s.canRedo(), false);
});
