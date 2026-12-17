// topi.js: a performance sent to the Pi over MIDI, where it plays at once
// (and is saved on its card, if asked). The messages are the Pi's upload
// protocol's (src/lua/scripts.lua):
//
//   F0 7D 4D 44 07 flags size(3) name F7     PERF (flags: 1 save it)
//   F0 7D 4D 44 02 seq(2) data F7            DATA: 256 bytes, packed 7 in 8
//   F0 7D 4D 44 03 hash(5) F7                END: FNV-1a of the file
//
// and the Pi answers each with F0 7D 4D 44 7F command status seq(2) F7.
// Each message waits for its answer, so a slow link (a 31250 baud MIDI
// cable) is not overrun. Web MIDI must give SysEx (the browser asks).
//
//   perfMessages(text, name, store)   the messages (Uint8Arrays) of a
//                                     performance file's text
//   const s = createSender({ request })    request: navigator.requestMIDIAccess
//   await s.open()        asks for MIDI with SysEx; then s.outputs (names);
//                         throws if refused or there is no Web MIDI
//   await s.send(output, messages, progress)   progress(done, total);
//                         throws an Error that says what went wrong (with
//                         .status, the Pi's, if it answered so: 6, played
//                         but not saved)
//   s.onChange            called when devices come and go

const Header = [0xF0, 0x7D, 0x4D, 0x44];
const Perf = 7, Data = 2, End = 3, Reply = 0x7F;
const Chunk = 256;
export const MaxName = 40;

// What each answer's status means (scripts.lua's M.Status)
export const Status = [
	'ok',
	'the Pi did not understand the message (a LuaMiniDexed 1.3 or older takes no performances over MIDI)',
	'a message was lost on the way (try again)',
	'the performance is too big',
	'the performance arrived damaged (try again)',
	'a Lua error on the Pi (see its log)',
	'the Pi could not save it (no performance folder on its card, or the bank is full)',
	'the Pi refuses uploads (lua.script_sysex = false; from network MIDI, lua.script_sysex_network = false)',
	'the Pi refused its name',
	'not loaded',
	'the Pi could not read it as a performance (see its log)',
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

export function perfMessages(text, name, store) {
	const bytes = new TextEncoder().encode(text);
	const msgs = [[...Header, Perf, store ? 1 : 0, ...num(bytes.length, 3),
		...[...piName(name)].map(c => c.charCodeAt(0)), 0xF7]];
	for (let i = 0, seq = 0; i < bytes.length; i += Chunk, seq++)
		msgs.push([...Header, Data, ...num(seq & 0x3FFF, 2), ...pack(bytes.subarray(i, i + Chunk)), 0xF7]);
	msgs.push([...Header, End, ...num(fnv1a(bytes), 5), 0xF7]);
	return msgs.map(m => new Uint8Array(m));
}

// An answer: { command, status, seq }, or null if it is not one
export function readReply(data) {
	if (data.length !== 10 || Header.some((b, i) => data[i] !== b) || data[4] !== Reply || data[9] !== 0xF7) return null;
	return { command: data[5], status: data[6], seq: data[7] | (data[8] << 7) };
}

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
	s.send = async (outputName, messages, progress = () => {}) => {
		const output = access && [...access.outputs.values()].find(o => (o.name || 'MIDI output') === outputName);
		if (!output) throw new Error(`no MIDI output ${outputName}`);
		const inputs = [...access.inputs.values()];
		let waiting = null;		// { command, resolve }
		const listen = e => {
			const r = readReply(e.data);
			if (r && waiting && r.command === waiting.command) waiting.resolve(r);
		};
		await Promise.all(inputs.map(i => i.open?.()));	// (a listener alone does not open a port)
		for (const i of inputs) i.addEventListener('midimessage', listen);
		try {
			for (let n = 0; n < messages.length; n++) {
				const m = messages[n];
				const last = n === messages.length - 1;
				const r = await new Promise(resolve => {
					const timer = setTimeout(() => resolve(null), last ? endTimeout : timeout);
					waiting = { command: m[4], resolve: r => { clearTimeout(timer); resolve(r); } };
					output.send(m);
				});
				waiting = null;
				if (!r) throw new Error(inputs.length
					? `no answer from the Pi on ${outputName} (it must be connected both ways: its answers come back on a MIDI input)`
					: 'no MIDI inputs: the Pi\'s answers cannot be heard');
				if (r.status !== 0)
					throw Object.assign(new Error(Status[r.status] ?? `the Pi answered ${r.status}`), { status: r.status });
				progress(n + 1, messages.length);
			}
		} finally {
			for (const i of inputs) i.removeEventListener('midimessage', listen);
		}
	};
	return s;
}
