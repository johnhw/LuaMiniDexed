// The live page's ways to a Pi (js/links.js): the bytes' messages, the address typed, and each way with a stand-in for the browser's
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { Ways, blePackets, bleBytes, messages, socketAddress } from '../site/js/links.js';

const split = (...pieces) => { const got = []; const take = messages(m => got.push([...m])); for (const p of pieces) take(Uint8Array.from(p)); return got; };
const soon = () => new Promise(r => setTimeout(r, 5));

test('a stream of bytes as messages, in any pieces', () => {
	assert.deepEqual(split([0x90, 60], [100, 61, 101, 0xC0, 5, 0xF8]), [[0x90, 60, 100], [0x90, 61, 101], [0xC0, 5], [0xF8]]);
	assert.deepEqual(split([0xF0, 1, 2], [0xFE, 3], [0xF7, 4, 5]), [[0xFE], [0xF0, 1, 2, 3, 0xF7]], 'what follows no status is dropped');
	assert.deepEqual(split([0xF0, 1, 0x80, 60, 0, 0xF7, 0xF6]), [[0x80, 60, 0], [0xF6]], 'a SysEx cut short is none');
});

test('an address as it is typed', () => {
	assert.equal(socketAddress(' minidexed.local '), 'ws://minidexed.local:8080/');
	assert.equal(socketAddress('http://192.0.2.5:81/x'), 'ws://192.0.2.5:81/');
	for (const bad of ['', 'a b', 'a:b']) assert.throws(() => socketAddress(bad), /not a name or an address/);
});

test('Bluetooth\'s packets there and back', () => {
	const sysex = [0xF0, ...Array.from({ length: 100 }, (_, i) => i), 0xF7];
	for (let most = 5; most < 40; most++) {
		const packets = blePackets(sysex, most, 4711), back = bleBytes();
		assert.ok(packets.every(p => p.length <= most && p[0] & 0x80));
		assert.deepEqual(packets.flatMap(p => back(p)), sysex);
	}
	assert.deepEqual(bleBytes()(Uint8Array.of(0x80, 0x81, 0x90, 60, 100, 0x82, 61, 100)), [0x90, 60, 100, 61, 100], 'two notes, one status');
});

test('the network: opened, both ways, gone; and no answer', async () => {
	let socket;
	class Socket { constructor(url) { this.url = url; this.sent = []; socket = this; } send(m) { this.sent.push([...m]); } close() { this.closed = true; } }
	const opening = Ways.network.open('pi.local', { Socket });
	assert.equal(socket.url, 'ws://pi.local:8080/');
	socket.onopen();
	const port = await opening;
	const got = [];
	let gone = 0;
	port.onclose = () => gone++;
	port.addEventListener('midimessage', e => got.push([...e.data]));
	port.send([0x90, 1, 2]);
	assert.deepEqual(socket.sent, [[0x90, 1, 2]]);
	socket.onmessage({ data: Uint8Array.of(0xF0, 1).buffer });
	socket.onmessage({ data: Uint8Array.of(2, 0xF7).buffer });
	assert.deepEqual(got, [[0xF0, 1, 2, 0xF7]]);
	socket.onclose();
	assert.equal(gone, 1);
	port.send([0xF8]);
	assert.equal(socket.sent.length, 1, 'not sent once it has gone');
	const none = Ways.network.open('pi.local', { Socket });
	socket.onclose();
	await assert.rejects(none, /no answer from pi\.local:8080.*network\.web_midi/);
	await assert.rejects(Ways.network.open('pi.local', { Socket, late: 5 }), /no answer/);
	assert.ok(socket.closed);
});

test('Bluetooth: one write at a time, what it says, and gone', async () => {
	const data = new EventTarget(), device = Object.assign(new EventTarget(), { name: 'MiniDexed' });
	let writing = 0;
	const sent = [];
	data.writeValueWithoutResponse = async p => { assert.equal(writing++, 0); await soon(); writing--; sent.push(p); };
	data.startNotifications = async () => {};
	device.gatt = { connect: async () => ({ getPrimaryService: async () => ({ getCharacteristic: async () => data }) }), disconnect() { device.left = true; } };
	const port = await Ways.bluetooth.open('', { api: { requestDevice: async () => device } });
	assert.equal(port.name, 'MiniDexed');
	const got = [], message = [0xF0, ...Array(60).fill(7), 0xF7], back = bleBytes();
	port.addEventListener('midimessage', e => got.push([...e.data]));
	port.send(message);
	await new Promise(r => setTimeout(r, 60));
	assert.deepEqual(sent.flatMap(p => back(p)), message);
	for (const p of blePackets(message, 20, 0)) {
		data.value = new DataView(p.buffer);
		data.dispatchEvent(new Event('characteristicvaluechanged'));
	}
	assert.deepEqual(got, [message]);
	let gone = 0;
	port.onclose = () => gone++;
	device.dispatchEvent(new Event('gattserverdisconnected'));
	assert.equal(gone, 1);
	assert.ok(device.left);
});

test('a serial cable: 31250, both ways, pulled out, closed', async () => {
	let feed, options;
	const sent = [];
	const cable = {
		open: async o => { options = o; }, close: async () => { cable.closed = true; },
		readable: new ReadableStream({ start(c) { feed = c; } }),
		writable: new WritableStream({ write(m) { sent.push([...m]); } }),
	};
	const api = { requestPort: async () => cable };
	const port = await Ways.serial.open('', { api });
	assert.equal(options.baudRate, 31250);
	const got = [];
	port.addEventListener('midimessage', e => got.push([...e.data]));
	port.send([0xB0, 1, 2]);
	feed.enqueue(Uint8Array.of(0x90, 60));
	feed.enqueue(Uint8Array.of(99));
	await soon();
	assert.deepEqual([sent, got], [[[0xB0, 1, 2]], [[0x90, 60, 99]]]);
	port.close();
	await soon();
	assert.ok(cable.closed && !cable.readable.locked);

	cable.readable = new ReadableStream({ start(c) { feed = c; } });
	cable.writable = new WritableStream({});
	const other = await Ways.serial.open('', { api });
	let gone = 0;
	other.onclose = () => gone++;
	feed.error(new Error('pulled out'));
	await soon();
	assert.equal(gone, 1);

	// a byte that came wrong (a framing error): the port gives another stream, and the connection goes on
	let next;
	cable.closed = false;
	cable.readable = new ReadableStream({ start(c) { feed = c; } });
	cable.writable = new WritableStream({});
	const third = await Ways.serial.open('', { api });
	third.onclose = () => gone++;
	const heard = [];
	third.addEventListener('midimessage', e => heard.push([...e.data]));
	const bad = feed;
	cable.readable = new ReadableStream({ start(c) { next = c; } });
	bad.error(new Error('framing'));
	await soon();
	next.enqueue(Uint8Array.of(0x90, 61, 98));
	await soon();
	assert.deepEqual([gone, heard], [1, [[0x90, 61, 98]]]);
	third.close();
	await soon();
	assert.ok(cable.closed && !cable.readable.locked && !cable.writable.locked);
});
