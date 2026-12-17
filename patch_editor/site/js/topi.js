// topi.js: the Pi over MIDI: a performance sent to it, where it plays at
// once (and is saved on its card, if asked), or its own fetched; a script
// sent to it. The messages are the Pi's upload protocol's
// (src/lua/scripts.lua):
//
//   F0 7D 4D 44 07 flags size(3) name F7     PERF (flags: 1 save it)
//   F0 7D 4D 44 01 flags size(3) name F7     BEGIN, of a script (flags: 1
//                                            keep it in lua/scripts; 3 in
//                                            lua/library)
//   F0 7D 4D 44 02 seq(2) data F7            DATA: 256 bytes, packed 7 in 8
//   F0 7D 4D 44 03 hash(5) F7                END: FNV-1a of the file
//   F0 7D 4D 44 08 00 F7                     GET: the Pi's performance,
//                                            answered 7E 08 size(3) hash(5)
//   F0 7D 4D 44 09 seq(2) F7                 READ a piece of it, answered
//                                            7E 09 seq(2) data (as DATA)
//
// and the Pi answers each with F0 7D 4D 44 7F command status seq(2) F7
// (but a GET or READ that is done, with its data). Each message waits for
// its answer, so a slow link (a 31250 baud MIDI cable) is not overrun.
// Web MIDI must give SysEx (the browser asks).
//
//   perfMessages(text, name, store)   the messages (Uint8Arrays) of a
//                                     performance file's text
//   scriptName(file)                  a script's name from its file's
//                                     ("arp.lua": arp), or null if the Pi
//                                     would not take it
//   scriptMessages(bytes, name, keep) a script's (keep: '', 'scripts' or
//                                     'library')
//   const s = createSender({ request })    request: navigator.requestMIDIAccess
//   await s.open()        asks for MIDI with SysEx; then s.outputs (names);
//                         throws if refused or there is no Web MIDI
//   await s.send(output, messages, progress)   progress(done, total);
//                         throws an Error that says what went wrong (with
//                         .status, the Pi's, if it answered so: 6, played
//                         but not saved)
//   await s.fetch(output, progress)   the Pi's performance: the file's text
//   s.onChange            called when devices come and go

const Header = [0xF0, 0x7D, 0x4D, 0x44];
const Begin = 1, Perf = 7, Data = 2, End = 3, Get = 8, Read = 9, Answer = 0x7E, Reply = 0x7F;
const Chunk = 256;
export const MaxName = 40;
export const Busy = 11;

// What each answer's status means (scripts.lua's M.Status)
export const Status = [
	'ok',
	'the Pi did not understand the message (LuaMiniDexed 1.3 and older cannot do this over MIDI)',
	'a message was lost on the way (try again)',
	'the performance is too big',
	'the performance arrived damaged (try again)',
	'the script has an error, and did not load (the Pi\'s log, and its Problems menu, say what)',
	'the Pi could not save it (no performance folder on its card, or the bank is full)',
	'the Pi refuses uploads (lua.script_sysex = false; from network MIDI, lua.script_sysex_network = false)',
	'the Pi refused its name',
	'not loaded',
	'the Pi could not read it as a performance (see its log)',
	'the Pi is busy loading a performance (try again)',
];

const num = (v, k) => Array.from({ length: k }, (_, i) => Math.floor(v / 128 ** i) % 128);

export function fnv1a(bytes) {
	let h = 0x811C9DC5;
	for (const b of bytes) h = Math.imul(h ^ b, 16777619) >>> 0;
	return h;
}

export function pack(bytes) {
	const out = [];
	for (let i = 0; i < bytes.length; i += 7) {
		const group = bytes.subarray(i, i + 7);
		out.push(group.reduce((high, b, k) => high | ((b >> 7) << k), 0));
		for (const b of group) out.push(b & 0x7F);
	}
	return out;
}

// The name as the Pi takes it: printable ASCII, up to MaxName
export const piName = name =>
	String(name ?? '').replace(/[^\x20-\x7E]/g, '_').trim().slice(0, MaxName) || 'Performance';

export function unpack(data) {
	const out = [];
	for (let i = 0; i < data.length; i += 8) {
		const high = data[i];
		for (let k = 0; k < 7 && i + 1 + k < data.length; k++) out.push(data[i + 1 + k] | (((high >> k) & 1) << 7));
	}
	return new Uint8Array(out);
}

function upload(bytes, first) {
	const msgs = [first];
	for (let i = 0, seq = 0; i < bytes.length; i += Chunk, seq++)
		msgs.push([...Header, Data, ...num(seq & 0x3FFF, 2), ...pack(bytes.subarray(i, i + Chunk)), 0xF7]);
	msgs.push([...Header, End, ...num(fnv1a(bytes), 5), 0xF7]);
	return msgs.map(m => new Uint8Array(m));
}

export function perfMessages(text, name, store) {
	const bytes = new TextEncoder().encode(text);
	return upload(bytes, [...Header, Perf, store ? 1 : 0, ...num(bytes.length, 3),
		...[...piName(name)].map(c => c.charCodeAt(0)), 0xF7]);
}

// A script's name, as the Pi takes it: letters, digits, _ and -, up to 32
export function scriptName(file) {
	const name = String(file ?? '').replace(/^.*[\\/]/, '').replace(/\.lua$/i, '');
	return /^[A-Za-z0-9_-]{1,32}$/.test(name) ? name : null;
}

export function scriptMessages(bytes, name, keep = '') {
	const flags = keep === 'library' ? 3 : keep === 'scripts' ? 1 : 0;
	return upload(bytes, [...Header, Begin, flags, ...num(bytes.length, 3),
		...[...name].map(c => c.charCodeAt(0)), 0xF7]);
}

// An answer: { command, status, seq }, or null if it is not one
export function readReply(data) {
	if (data.length !== 10 || Header.some((b, i) => data[i] !== b) || data[4] !== Reply || data[9] !== 0xF7) return null;
	return { command: data[5], status: data[6], seq: data[7] | (data[8] << 7) };
}

// An answer with data (to GET or READ): { command, body }, or null
export function readAnswer(data) {
	if (data.length < 7 || Header.some((b, i) => data[i] !== b) || data[4] !== Answer || data[data.length - 1] !== 0xF7) return null;
	return { command: data[5], body: data.subarray(6, data.length - 1) };
}

const number = (bytes, k) => Array.from(bytes.subarray(0, k)).reduce((v, b, i) => v + b * 128 ** i, 0);

export function createSender({ request, timeout = 3000, endTimeout = 10000 } = {}) {
	request ??= globalThis.navigator?.requestMIDIAccess?.bind(globalThis.navigator);
	let access = null;
	const s = { outputs: [], onChange: () => {} };
	function list() {
		s.outputs = access ? [...access.outputs.values()].map(o => o.name || 'MIDI output') : [];
	}
	s.open = async () => {
		if (!request) throw new Error('this browser has no Web MIDI (Chrome, Edge and Firefox have it)');
		if (!access) {
			try {
				access = await request({ sysex: true });
			} catch (e) {
				throw new Error(`the browser refused MIDI with SysEx (${e?.message || e})`);
			}
			access.addEventListener?.('statechange', () => { list(); s.onChange(); });
		}
		list();
	};
	// Talks to the Pi on outputName: fn(ask), where ask(message, ms) is
	// the Pi's answer, { status } or { body } (a GET's or READ's data),
	// and throws if none comes or it is not ok
	async function talk(outputName, fn) {
		const output = access && [...access.outputs.values()].find(o => (o.name || 'MIDI output') === outputName);
		if (!output) throw new Error(`no MIDI output ${outputName}`);
		const inputs = [...access.inputs.values()];
		let waiting = null;		// { command, resolve }
		const listen = e => {
			if (!waiting) return;
			const r = readReply(e.data) ?? readAnswer(e.data);
			if (r && r.command === waiting.command) waiting.resolve(r);
		};
		await Promise.all(inputs.map(i => i.open?.()));	// (a listener alone does not open a port)
		for (const i of inputs) i.addEventListener('midimessage', listen);
		const ask = async (m, ms) => {
			const r = await new Promise(resolve => {
				const timer = setTimeout(() => resolve(null), ms);
				waiting = { command: m[4], resolve: r => { clearTimeout(timer); resolve(r); } };
				output.send(m);
			});
			waiting = null;
			if (!r) throw new Error(inputs.length
				? `no answer from the Pi on ${outputName} (it must be connected both ways: its answers come back on a MIDI input)`
				: 'no MIDI inputs: the Pi\'s answers cannot be heard');
			if (r.status)
				throw Object.assign(new Error(Status[r.status] ?? `the Pi answered ${r.status}`), { status: r.status });
			return r;
		};
		try {
			return await fn(ask);
		} finally {
			for (const i of inputs) i.removeEventListener('midimessage', listen);
		}
	}
	s.send = (outputName, messages, progress = () => {}) => talk(outputName, async ask => {
		for (let n = 0; n < messages.length; n++) {
			await ask(messages[n], n === messages.length - 1 ? endTimeout : timeout);
			progress(n + 1, messages.length);
		}
	});
	s.fetch = (outputName, progress = () => {}) => talk(outputName, async ask => {
		const head = (await ask(new Uint8Array([...Header, Get, 0, 0xF7]), endTimeout)).body;
		if (!head || head.length < 8) throw new Error('the Pi\'s answer was not understood');
		const size = number(head, 3), hash = number(head.subarray(3), 5);
		const parts = [];
		let got = 0;
		for (let seq = 0; got < size; seq++) {
			const body = (await ask(new Uint8Array([...Header, Read, ...num(seq, 2), 0xF7]), timeout)).body;
			const piece = unpack(body.subarray(2));
			if ((body[0] | (body[1] << 7)) !== seq || !piece.length) throw new Error('a piece of the performance was lost (try again)');
			parts.push(piece);
			got += piece.length;
			progress(Math.min(got, size), size);
		}
		const bytes = new Uint8Array(got);
		let at = 0;
		for (const p of parts) { bytes.set(p, at); at += p.length; }
		if (got !== size || fnv1a(bytes) !== hash) throw new Error('the performance arrived damaged (try again)');
		return new TextDecoder().decode(bytes);
	});
	return s;
}
