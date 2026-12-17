// Send to Pi (topi.js): the messages, as tools/lua-sysex.py perf makes
// them and scripts.lua reads them, and the sender, with Web MIDI faked:
// each message waits for the Pi's answer; an error answer, no answer and
// a refused browser are said.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { perfMessages, readReply, fnv1a, pack, piName, createSender, Status } from '../site/js/topi.js';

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
});

test('answers', () => {
	assert.deepEqual(readReply([0xF0, 0x7D, 0x4D, 0x44, 0x7F, 2, 0, 5, 1, 0xF7]), { command: 2, status: 0, seq: 133 });
	assert.equal(readReply([0xF0, 0x7D, 0x4D, 0x44, 0x02, 2, 0, 5, 1, 0xF7]), null);
	assert.equal(readReply([0xF0, 0x43, 0x10]), null);
});

// A faked Pi: answers each message on its input, with answer(message)'s status
function fakeAccess(answer = () => 0) {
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
			e.data = new Uint8Array([0xF0, 0x7D, 0x4D, 0x44, 0x7F, m[4], status, m[4] === 2 ? m[5] : 0, m[4] === 2 ? m[6] : 0, 0xF7]);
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
	await s.send('Pi', msgs, (d, n) => seen.push(`${d}/${n}`));
	assert.equal(ok.sent.length, msgs.length);
	assert.ok(ok.input.opened);
	assert.equal(seen.at(-1), `${msgs.length}/${msgs.length}`);

	const bad = fakeAccess(m => (m[4] === 3 ? 10 : 0));
	const b = createSender({ request: async () => bad.access });
	await b.open();
	await assert.rejects(b.send('Pi', msgs), { message: Status[10] });

	const old = fakeAccess(m => (m[4] === 7 ? 1 : 0));
	const o = createSender({ request: async () => old.access });
	await o.open();
	await assert.rejects(o.send('Pi', msgs), /1\.3 or older/);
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
