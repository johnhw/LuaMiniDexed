// The Pi over MIDI (topi.js): the messages, as tools/lua-sysex.py makes
// them and scripts.lua reads them, and the sender, with Web MIDI faked:
// each message waits for the Pi's answer; an error answer, no answer and
// a refused browser are said. Fetching: the Pi's performance, piece by
// piece, checked.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { fnv1a, pack, unpack, piProtocol } from '../site/js/topi.js';

const sysex = JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')).sysex;
const { perfMessages, scriptMessages, scriptName, readReply, readAnswer, piName, createSender, Status } = piProtocol(sysex);
const Busy = Status.busy;

const hex = m => [...m].map(b => b.toString(16).toUpperCase().padStart(2, '0')).join(' ');

test('the hash, the packing and the name', () => {
	const bytes = s => new TextEncoder().encode(s);
	assert.equal(fnv1a(bytes('')), 0x811C9DC5);
	assert.equal(fnv1a(bytes('a')), 0xE40C292C);
	assert.equal(fnv1a(bytes('foobar')), 0xBF9CF968);
	assert.deepEqual(pack(new Uint8Array([0x80, 1, 2, 3, 4, 5, 6, 0xFF])), [1, 0, 1, 2, 3, 4, 5, 6, 1, 0x7F]);
	assert.equal(piName('Padé \t'), 'Pad_ _');
	assert.equal(piName(''), 'Performance');
	assert.equal(piName('x'.repeat(50)).length, 40);
	for (const n of [0, 1, 6, 7, 8, 13, 14, 15, 256]) {
		const b = Uint8Array.from({ length: n }, (_, i) => (i * 37 + 200) & 0xFF);
		assert.deepEqual(unpack(new Uint8Array(pack(b))), b, `${n} bytes`);
	}
	assert.equal(scriptName('arpeggio.lua'), 'arpeggio');
	assert.equal(scriptName('C:\\x\\my-arp_2.LUA'), 'my-arp_2');
	assert.equal(scriptName('/a/b/two words.lua'), null);
	assert.equal(scriptName(`${'x'.repeat(33)}.lua`), null);
	assert.equal(scriptName('.lua'), null);
});

test('the messages are tools/lua-sysex.py\'s', (t) => {
	const file = new URL('../site/demo/performance.json', import.meta.url);
	const text = readFileSync(file, 'utf8');
	const name = JSON.parse(text).name;
	let python;
	try {
		python = execFileSync('python3', [new URL('../../tools/lua-sysex.py', import.meta.url).pathname,
			'perf', file.pathname, '--store', '--hex'], { encoding: 'utf8' }).trim().split('\n');
	} catch {
		return t.skip('no python3');
	}
	const msgs = perfMessages(text, name, true);
	assert.deepEqual(msgs.map(hex), python);
	assert.equal(msgs[0][4], 7, 'PERF');
	assert.equal(msgs[0][5], 1, 'saved');
	assert.equal(perfMessages(text, name, false)[0][5], 0);
	// a name given to the tool is in the file that it sends too, which the Pi goes by
	const other = execFileSync('python3', [new URL('../../tools/lua-sysex.py', import.meta.url).pathname, 'perf', file.pathname, '--name', 'Beat One', '--hex'], { encoding: 'utf8' })
		.trim().split('\n').map(l => Uint8Array.from(l.split(' '), h => parseInt(h, 16)));
	const sent = JSON.parse(new TextDecoder().decode(Uint8Array.from(other.slice(1, -1).flatMap(m => [...unpack(m.subarray(7, -1))]))));
	assert.deepEqual([sent, String.fromCharCode(...other[0].subarray(9, -1))], [{ ...JSON.parse(text), name: 'Beat One' }, 'Beat One']);
});

test('a script\'s messages are tools/lua-sysex.py\'s', (t) => {
	const file = new URL('../../examples/scripts/arpeggio.lua', import.meta.url);
	const bytes = new Uint8Array(readFileSync(file));
	const py = args => execFileSync('python3', [new URL('../../tools/lua-sysex.py', import.meta.url).pathname,
		'load', file.pathname, ...args, '--hex'], { encoding: 'utf8' }).trim().split('\n');
	let python;
	try { python = { '': py([]), scripts: py(['--store']), library: py(['--library']) }; } catch { return t.skip('no python3'); }
	for (const [keep, want] of Object.entries(python)) {
		const msgs = scriptMessages(bytes, 'arpeggio', keep);
		assert.deepEqual(msgs.map(hex), want, keep);
		assert.equal(msgs[0][4], 1, 'BEGIN');
	}
	assert.deepEqual([0, 1, 3], ['', 'scripts', 'library'].map(k => scriptMessages(bytes, 'a', k)[0][5]));
});

test('answers', () => {
	assert.deepEqual(readReply([0xF0, 0x7D, 0x4D, 0x44, 0x7F, 2, 0, 5, 1, 0xF7]), { command: 2, status: 0, seq: 133 });
	assert.equal(readReply([0xF0, 0x7D, 0x4D, 0x44, 0x02, 2, 0, 5, 1, 0xF7]), null);
	assert.equal(readReply([0xF0, 0x43, 0x10]), null);
	const a = readAnswer(new Uint8Array([0xF0, 0x7D, 0x4D, 0x44, 0x7E, 9, 1, 0, 5, 0xF7]));
	assert.equal(a.command, 9);
	assert.deepEqual([...a.body], [1, 0, 5]);
	assert.equal(readAnswer(new Uint8Array([0xF0, 0x7D, 0x4D, 0x44, 0x7F, 9, 1, 0, 0, 0xF7])), null);
});

// A faked Pi: answers each message on its input, with answer(message)'s status, and an END with the number seq
function fakeAccess(answer = () => 0, seq = 0) {
	const input = new EventTarget();
	input.name = 'Pi';
	input.open = async () => { input.opened = true; };
	const sent = [];
	const output = {
		name: 'Pi',
		send(m) {
			sent.push(m);
			const status = answer(m);
			if (status === null) return;
			const e = new Event('midimessage');
			e.data = new Uint8Array([0xF0, 0x7D, 0x4D, 0x44, 0x7F, m[4], status, ...(m[4] === 2 ? m.slice(5, 7) : m[4] === 3 ? [seq & 127, seq >> 7] : [0, 0]), 0xF7]);
			queueMicrotask(() => input.dispatchEvent(e));
		},
	};
	return { access: { inputs: new Map([['i', input]]), outputs: new Map([['o', output]]), addEventListener() {} }, sent, input };
}

test('sending: every message answered, progress, errors said', async () => {
	const msgs = perfMessages('{"format": "minidexed"}'.repeat(30), 'Pad', false);
	const ok = fakeAccess();
	const s = createSender({ request: async () => ok.access });
	await s.open();
	assert.deepEqual(s.outputs, ['Pi']);
	const seen = [];
	assert.equal(await s.send('Pi', msgs, (d, n) => seen.push(`${d}/${n}`)), null, 'where it is saved: not told');
	assert.equal(ok.sent.length, msgs.length);
	assert.ok(ok.input.opened);
	assert.equal(seen.at(-1), `${msgs.length}/${msgs.length}`);

	// saved: its bank and number (tests/lua/perfsysex.lua has the Pi's side of it)
	for (const [seq, bank, number] of [[122, 1, 123], [128, 2, 1], [16383, 128, 128]]) {
		const saves = createSender({ request: async () => fakeAccess(() => 0, seq).access });
		await saves.open();
		assert.deepEqual(await saves.send('Pi', msgs), { bank, number });
	}

	const bad = fakeAccess(m => (m[4] === 3 ? 10 : 0));
	const b = createSender({ request: async () => bad.access });
	await b.open();
	await assert.rejects(b.send('Pi', msgs), { message: /could not read it as a performance/, status: Status.bad_file });

	const old = fakeAccess(m => (m[4] === 7 ? 1 : 0));
	const o = createSender({ request: async () => old.access });
	await o.open();
	await assert.rejects(o.send('Pi', msgs), /1\.3 and older/);
	assert.equal(old.sent.length, 1, 'stops at the first refusal');

	const silent = fakeAccess(() => null);
	const q = createSender({ request: async () => silent.access, timeout: 20, endTimeout: 20 });
	await q.open();
	await assert.rejects(q.send('Pi', msgs), /no answer/);
	await assert.rejects(q.send('Other', msgs), /no MIDI output Other/);

	const refused = createSender({ request: async () => { throw new Error('denied'); } });
	await assert.rejects(refused.open(), /refused MIDI with SysEx \(denied\)/);
	const none = createSender({ request: null });
	none.open = none.open;
});

// A faked Pi that has a performance: GET and READ answered as scripts.lua
// answers them (busy times first, a piece spoiled if asked)
function fakePi(text, { busy = 0, spoil = -1, chunk = 256 } = {}) {
	const bytes = new TextEncoder().encode(text);
	const input = new EventTarget();
	input.open = async () => {};
	const sent = [];
	const num = (v, k) => Array.from({ length: k }, (_, i) => Math.floor(v / 128 ** i) % 128);
	const answer = m => {
		const e = new Event('midimessage');
		e.data = new Uint8Array(m);
		queueMicrotask(() => input.dispatchEvent(e));
	};
	const output = {
		name: 'Pi',
		send(m) {
			sent.push(m);
			const reply = status => answer([0xF0, 0x7D, 0x4D, 0x44, 0x7F, m[4], status, 0, 0, 0xF7]);
			if (m[4] === 8) {
				if (busy-- > 0) return reply(Busy);
				return answer([0xF0, 0x7D, 0x4D, 0x44, 0x7E, 8, ...num(bytes.length, 3), ...num(fnv1a(bytes), 5), 0xF7]);
			}
			if (m[4] === 9) {
				const seq = m[5] | (m[6] << 7);
				const piece = bytes.slice(seq * chunk, (seq + 1) * chunk);
				if (!piece.length) return reply(2);
				if (seq === spoil) piece[0] ^= 1;
				return answer([0xF0, 0x7D, 0x4D, 0x44, 0x7E, 9, ...num(seq, 2), ...pack(piece), 0xF7]);
			}
			reply(1);
		},
	};
	return { access: { inputs: new Map([['i', input]]), outputs: new Map([['o', output]]), addEventListener() {} }, sent };
}

test('fetching the Pi\'s performance: piece by piece, checked', async () => {
	const text = readFileSync(new URL('../site/demo/performance.json', import.meta.url), 'utf8') + 'é ü\n';
	const pi = fakePi(text);
	const s = createSender({ request: async () => pi.access });
	await s.open();
	const seen = [];
	assert.equal(await s.fetch('Pi', (d, n) => seen.push([d, n])), text);
	const size = new TextEncoder().encode(text).length;
	assert.equal(pi.sent.length, 1 + Math.ceil(size / 256), 'a GET, then a READ a piece');
	assert.deepEqual(seen.at(-1), [size, size]);
	assert.deepEqual([...pi.sent[0]], [0xF0, 0x7D, 0x4D, 0x44, 8, 0, 0xF7]);
	assert.deepEqual([...pi.sent[2]], [0xF0, 0x7D, 0x4D, 0x44, 9, 1, 0, 0xF7]);

	const empty = fakePi('');
	const e = createSender({ request: async () => empty.access });
	await e.open();
	assert.equal(await e.fetch('Pi'), '');

	const busy = fakePi(text, { busy: 1 });
	const b = createSender({ request: async () => busy.access });
	await b.open();
	await assert.rejects(b.fetch('Pi'), { status: Busy });
	assert.equal(await b.fetch('Pi'), text, 'then it is done');

	const spoilt = fakePi(text, { spoil: 2 });
	const d = createSender({ request: async () => spoilt.access });
	await d.open();
	await assert.rejects(d.fetch('Pi'), /damaged/);

	const old = fakeAccess(m => (m[4] === 8 ? 1 : 0));
	const o = createSender({ request: async () => old.access });
	await o.open();
	await assert.rejects(o.fetch('Pi'), /1\.3 and older/);
});
