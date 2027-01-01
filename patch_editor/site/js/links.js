// links.js: the ways to a Pi that are no MIDI port of this computer's: over the network, by Bluetooth, by a USB
// serial cable. Each gives a port that topi.js's sender takes beside Web MIDI's (s.add).
//
//   Ways                      { network, bluetooth, serial }: each { label, there(), open(address) }
//     there()                 whether this browser has it
//     await open(address)     the port; the browser asks the user first (so: from a click). Throws an Error that
//                             says what went wrong. address: network's alone, a name or an address, ":" and a port
//   a port:
//     name
//     send(bytes)             a message
//     addEventListener('midimessage', fn), removeEventListener     fn({ data }): one message
//     close()
//     onclose                 called when it has gone, unless by close()
//   messages(fn)              fn(message) for each of a stream of MIDI bytes: what it gives takes them, in pieces of any size
//   socketAddress(text)       "ws://minidexed.local:8080/" of what was typed; throws if it is no address
//   blePackets(bytes, most, ms), bleBytes()     MIDI over Bluetooth's packets (src/ble/blemidi.cpp has the Pi's side)

const Lengths = [3, 3, 3, 3, 2, 2, 3];		// a message's, by its status: 0x80 to 0xE0
const System = { 0xF1: 2, 0xF2: 3, 0xF3: 2, 0xF6: 1 };

export function messages(fn) {
	let m = [], length = 0;
	return bytes => {
		for (const b of bytes) {
			if (b >= 0xF8) { fn(Uint8Array.of(b)); continue; }	// (real time: in the middle of anything)
			if (b === 0xF7) {
				if (m[0] === 0xF0) fn(Uint8Array.from([...m, b]));
				m = [];
				length = 0;
				continue;
			}
			if (b >= 0x80) {
				m = [b];
				length = b === 0xF0 ? Infinity : b < 0xF0 ? Lengths[(b >> 4) - 8] : System[b] ?? 0;
			} else if (length) m.push(b);
			if (length && m.length === length) {
				fn(Uint8Array.from(m));
				m = m[0] < 0xF0 ? [m[0]] : [];			// (the next may have no status of its own)
				if (!m.length) length = 0;
			}
		}
	};
}

// What the three have in common. write(bytes), end(): the way's own; arrived(bytes), gone(): what it calls
function createPort(name, write, end) {
	const events = new EventTarget();
	let open = true;
	const port = {
		name,
		onclose: () => {},
		send: bytes => { if (open) write(Uint8Array.from(bytes)); },
		addEventListener: (...a) => events.addEventListener(...a),
		removeEventListener: (...a) => events.removeEventListener(...a),
		close: () => { if (open) { open = false; end(); } },
	};
	const arrived = messages(data => events.dispatchEvent(Object.assign(new Event('midimessage'), { data })));
	return { port, arrived, gone: () => { if (open) { open = false; end(); port.onclose(); } } };
}

// ---- the network: a WebSocket to the Pi (network.web_midi, src/net/webmidi.h)

const Port = 8080;			// network.web_midi_port's default

export function socketAddress(text) {
	let host = text.trim().replace(/^(wss?|https?):\/\//i, '').replace(/\/.*$/, '');
	if (!/^[\w.-]+(:\d{1,5})?$/.test(host)) throw new Error(`"${text}" is not a name or an address, such as minidexed.local or 192.0.2.5`);
	if (!host.includes(':')) host += `:${Port}`;
	return `ws://${host}/`;
}

function network(address, { Socket = globalThis.WebSocket, late = 15000 } = {}) {
	const url = socketAddress(address);
	return new Promise((resolve, reject) => {
		let socket;
		const no = () => reject(new Error(`no answer from ${url.slice(5, -1)} (the Pi must be on this network, with network.web_midi = true in its minidexed.lua)${
			globalThis.location?.protocol === 'https:' ? '. This page is from the web, and the browser may not let it: try it as a file on this computer' : ''}`));
		try { socket = new Socket(url); } catch { return no(); }	// (a page from https, in a browser that never lets it)
		socket.binaryType = 'arraybuffer';
		const timer = setTimeout(() => { socket.close(); no(); }, late);	// (the browser may be asking the user meanwhile)
		const { port, arrived, gone } = createPort(url.slice(5, -1), m => socket.send(m), () => socket.close());
		socket.onopen = () => { clearTimeout(timer); resolve(port); };
		socket.onmessage = e => arrived(new Uint8Array(e.data));
		socket.onclose = () => { clearTimeout(timer); no(); gone(); };
	});
}

// ---- Bluetooth: the MIDI service (bluetooth.midi, a kernel that has it)

const Service = '03b80e5a-ede8-4b33-a751-6ce34ec4c700', Data = '7772e5db-3868-4112-a1a9-f2669d106bf3';
const Most = 20;			// bytes a packet: what every connection takes (a page is not told of more)

export function blePackets(bytes, most, ms) {
	const head = 0x80 | (ms >> 7 & 0x3F), time = 0x80 | (ms & 0x7F), out = [];
	for (let i = 0; i < bytes.length;) {
		const p = i ? [head] : [head, time];
		while (i < bytes.length) {
			const end = i > 0 && bytes[i] === 0xF7;			// (the end has a time of its own)
			if (p.length + (end ? 2 : 1) > most) break;
			if (end) p.push(time);
			p.push(bytes[i++]);
		}
		out.push(Uint8Array.from(p));
	}
	return out;
}

// A function that gives a packet's MIDI bytes, without the times. (A packet that goes on with a SysEx has no time first)
export function bleBytes() {
	return packet => {
		const out = [];
		let time = false;
		for (const b of packet.subarray(1)) {
			if (b < 0x80) { time = false; out.push(b); continue; }
			if (!time) { time = true; continue; }
			time = false;
			out.push(b);
		}
		return out;
	};
}

async function bluetooth(_, { api = globalThis.navigator?.bluetooth } = {}) {
	const device = await api.requestDevice({ filters: [{ services: [Service] }] });
	const data = await device.gatt.connect().then(s => s.getPrimaryService(Service)).then(s => s.getCharacteristic(Data));
	// (one write at a time: another meanwhile is refused)
	let last = Promise.resolve();
	const write = m => {
		for (const p of blePackets(m, Most, Math.floor(performance.now()) & 0x1FFF))
			last = last.then(() => data.writeValueWithoutResponse(p)).catch(() => gone());
	};
	const { port, arrived, gone } = createPort(device.name || 'Bluetooth', write, () => device.gatt.disconnect());
	const bytes = bleBytes();
	data.addEventListener('characteristicvaluechanged', e => {
		const { buffer, byteOffset, byteLength } = e.target.value;
		arrived(bytes(new Uint8Array(buffer, byteOffset, byteLength)));
	});
	device.addEventListener('gattserverdisconnected', gone);
	await data.startNotifications();
	return port;
}

// ---- a USB serial cable, to the Pi's MIDI pins (midi.baud_rate: 31250, MIDI's own)

async function serial(_, { api = globalThis.navigator?.serial, baudRate = 31250 } = {}) {
	const cable = await api.requestPort();
	await cable.open({ baudRate });
	let reader = cable.readable.getReader(), ended = false;
	const writer = cable.writable.getWriter();
	const tried = async f => { try { await f(); } catch { /* (pulled out) */ } };
	const { port, arrived, gone } = createPort('USB serial', m => { writer.write(m).catch(() => gone()); }, async () => {
		// (each whatever came of the one before: a port with a lock left on it stays open, and no Connect gets it again)
		ended = true;
		await tried(() => reader.cancel());
		await tried(() => reader.releaseLock());
		await tried(() => writer.close());
		await tried(() => writer.releaseLock());
		await tried(() => cable.close());
	});
	(async () => {
		// (a byte that came wrong ends what is read, and the port gives another to read on from; one pulled out gives none)
		for (let was = null; !ended && cable.readable && cable.readable !== was;) {
			was = cable.readable;
			try {
				if (was.locked === false) reader = was.getReader();
				for (;;) {
					const { value, done } = await reader.read();
					if (done) { ended = true; break; }
					arrived(value);
				}
			} catch { await tried(() => reader.releaseLock()); }
		}
		gone();
	})();
	return port;
}

export const Ways = {
	network: { label: 'Network', there: () => typeof globalThis.WebSocket === 'function', open: network },
	bluetooth: { label: 'Bluetooth', there: () => !!globalThis.navigator?.bluetooth, open: bluetooth },
	serial: { label: 'USB serial', there: () => !!globalThis.navigator?.serial, open: serial },
};
