// topi.js: the Pi over MIDI: a performance sent to it, where it plays at
// once (and is saved on its card, if asked), or its own fetched; a script
// sent to it. The messages are the Pi's upload protocol's
// (src/lua/upload.lua):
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
//   F0 7D 4D 44 08 what ... F7               GET of another text: 1, what the
//                                            synth has; 2 bank(3), its voices
//   F0 7D 4D 44 0B number(2) text F7         ASK: values asked for, set or
//                                            watched by name (remote.js; the
//                                            Pi's remote.lua), as JSON in
//                                            ASCII; answered 7E 0B number(2)
//                                            text
//
// and the Pi answers each with F0 7D 4D 44 7F command status seq(2) F7
// (but a GET or READ that is done, with its data; the seq of a saved
// performance's END is its place: (bank - 1) * 128 + number - 1). Each message waits for
// its answer, so a slow link (a 31250 baud MIDI cable) is not overrun.
// Web MIDI must give SysEx (the browser asks). The numbers (the header,
// the commands, the statuses, the sizes) are the schema's sysex section,
// written from upload.lua (tools/export-editor-schema.lua).
//
//   fnv1a(bytes), pack(bytes), unpack(data)   the hash and the 7-in-8
//                                     packing
//   outputOf(names, last)             which MIDI output to offer: the last used, or one like a Pi's
//   const p = piProtocol(schema.sysex)
//   p.Status                          the statuses by name (upload.lua's
//                                     M.Status: p.Status.busy)
//   p.MaxName, p.MaxScriptName        the longest performance and script
//                                     names it takes
//   p.MaxScript, p.MaxPerformance     the largest script and performance
//                                     file it takes (bytes)
//   p.piName(name)                    the name as the Pi takes it
//   p.perfMessages(text, name, store)   the messages (Uint8Arrays) of a
//                                     performance file's text
//   p.scriptName(file)                a script's name from its file's
//                                     ("arp.lua": arp), or null if the Pi
//                                     would not take it
//   p.scriptMessages(bytes, name, keep) a script's (keep: '', 'scripts' or
//                                     'library')
//   p.readReply(data), p.readAnswer(data)   an answer: { command, status,
//                                     seq } or { command, body }, or null
//   const s = p.createSender({ request })    request: navigator.requestMIDIAccess
//   await s.open()        asks for MIDI with SysEx; then s.outputs (names);
//                         throws if refused or there is no Web MIDI
//   s.add(port)           one that is not Web MIDI's (links.js) among the outputs,
//                         by its name, until s.remove(port)
//   await s.send(output, messages, progress)   progress(done, total);
//                         throws an Error that says what went wrong (with
//                         .status, the Pi's, if it answered so: Status.
//                         store_failed, played but not saved). Gives where a
//                         performance was saved, { bank, number } from 1, or
//                         null (a script; not saved; a Pi that does not tell)
//   await s.fetch(output, progress)   the Pi's performance: the file's text
//   const link = await s.connect(output)     to talk as long as it takes:
//     await link.ask(message, ms, match)     its answer (that match(answer) says
//                         is); an error is thrown, with .silent if none came
//     await link.text(what, more, progress, kept)  a GET's text (what: p.What's; more:
//                         the bytes that follow it), read and checked. kept
//                         (what it was the last time, { hash, size, text }): only
//                         asked for if it is not the same; it is put in it
//     await link.request(number, what, ms)   an ASK's answer, parsed
//     link.onTold(number, answer)            an answer nobody waits for: what a
//                         watch tells
//     link.close()
//   s.onChange            called when devices come and go

const Chunk = 256;			// bytes a DATA message carries (the Pi takes any)

// What each answer's status means, by its name (upload.lua's M.Status)
const Messages = {
	bad_message: 'the Pi did not understand the message (LuaMiniDexed 1.3 and older cannot do this over MIDI)',
	no_transfer: 'a message was lost on the way (try again)',
	too_big: 'it is too big',
	bad_data: 'what was sent arrived damaged (try again)',
	lua_error: 'the script has an error, and did not load (the Pi\'s log, and its Problems menu, say what)',
	store_failed: 'the Pi could not save it (no performance folder on its card, or the bank is full; or the card is full or read-only)',
	disabled: 'the Pi refuses uploads (lua.script_sysex = false; from network MIDI, lua.script_sysex_network = false)',
	bad_name: 'the Pi refused its name',
	not_loaded: 'not loaded',
	bad_file: 'the Pi could not read it as a performance (see its log)',
	busy: 'the Pi is busy loading a performance (try again)',
};

const num = (v, k) => Array.from({ length: k }, (_, i) => Math.floor(v / 128 ** i) % 128);
const number = (bytes, k) => Array.from(bytes.subarray(0, k)).reduce((v, b, i) => v + b * 128 ** i, 0);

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

export function unpack(data) {
	const out = [];
	for (let i = 0; i < data.length; i += 8) {
		const high = data[i];
		for (let k = 0; k < 7 && i + 1 + k < data.length; k++) out.push(data[i + 1 + k] | (((high >> k) & 1) << 7));
	}
	return new Uint8Array(out);
}

// The output to offer of those there: the one used last, else one that sounds like a Pi, else the first
export const outputOf = (names, last) => (names.includes(last) ? last : names.find(n => /minidexed|pi\b/i.test(n)) ?? names[0]);

export function piProtocol(sysex) {
	const Header = sysex.header, C = sysex.commands, Status = sysex.status;
	const MaxName = sysex.max_name, MaxScriptName = sysex.max_script_name;
	const What = sysex.texts;		// (what a GET asks for, by name)
	const statusName = new Map(Object.entries(Status).map(([k, v]) => [v, k]));
	const message = status => Messages[statusName.get(status)] ?? `the Pi answered ${status}`;

	// The name as the Pi takes it: printable ASCII, up to MaxName
	const piName = name =>
		String(name ?? '').replace(/[^\x20-\x7E]/g, '_').trim().slice(0, MaxName) || 'Performance';

	function upload(bytes, first) {
		const msgs = [first];
		for (let i = 0, seq = 0; i < bytes.length; i += Chunk, seq++)
			msgs.push([...Header, C.data, ...num(seq & 0x3FFF, 2), ...pack(bytes.subarray(i, i + Chunk)), 0xF7]);
		msgs.push([...Header, C.end, ...num(fnv1a(bytes), 5), 0xF7]);
		return msgs.map(m => new Uint8Array(m));
	}

	function perfMessages(text, name, store) {
		const bytes = new TextEncoder().encode(text);
		return upload(bytes, [...Header, C.perf, store ? 1 : 0, ...num(bytes.length, 3),
			...[...piName(name)].map(c => c.charCodeAt(0)), 0xF7]);
	}

	// A script's name, as the Pi takes it: letters, digits, _ and -, up to
	// MaxScriptName
	function scriptName(file) {
		const name = String(file ?? '').replace(/^.*[\\/]/, '').replace(/\.lua$/i, '');
		return name.length <= MaxScriptName && /^[A-Za-z0-9_-]+$/.test(name) ? name : null;
	}

	function scriptMessages(bytes, name, keep = '') {
		const flags = keep === 'library' ? 3 : keep === 'scripts' ? 1 : 0;
		return upload(bytes, [...Header, C.begin, flags, ...num(bytes.length, 3),
			...[...name].map(c => c.charCodeAt(0)), 0xF7]);
	}

	// An answer: { command, status, seq }, or null if it is not one
	function readReply(data) {
		if (data.length !== 10 || Header.some((b, i) => data[i] !== b) || data[4] !== C.reply || data[9] !== 0xF7) return null;
		return { command: data[5], status: data[6], seq: data[7] | (data[8] << 7) };
	}

	// An answer with data (to GET or READ): { command, body }, or null
	function readAnswer(data) {
		if (data.length < 7 || Header.some((b, i) => data[i] !== b) || data[4] !== C.send || data[data.length - 1] !== 0xF7) return null;
		return { command: data[5], body: data.subarray(6, data.length - 1) };
	}

	// A request by name, number its own (14 bits), and an answer's text; and the
	// number an answer to one has
	const askMessage = (number, what) => new Uint8Array([...Header, C.ask, ...num(number, 2),
		...[...JSON.stringify(what).replace(/[\u0080-\uffff]/g, c => `\\u${c.charCodeAt(0).toString(16).padStart(4, '0')}`)].map(c => c.charCodeAt(0)), 0xF7]);
	const parsed = body => JSON.parse(String.fromCharCode(...body.subarray(2)));
	const numberOf = r => (r.body ? r.body[0] | (r.body[1] << 7) : r.seq);

	function createSender({ request, timeout = 3000, endTimeout = 10000 } = {}) {
		request ??= globalThis.navigator?.requestMIDIAccess?.bind(globalThis.navigator);
		let access = null;
		const added = new Map();	// name -> port
		const s = { outputs: [], onChange: () => {} };
		function list() {
			s.outputs = [...added.keys(), ...(access ? [...access.outputs.values()].map(o => o.name || 'MIDI output') : [])];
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
		s.add = port => { added.set(port.name, port); list(); s.onChange(); };
		s.remove = port => { if (added.get(port.name) === port) added.delete(port.name); list(); s.onChange(); };
		s.connect = async outputName => {
			const own = added.get(outputName);
			const output = own ?? (access && [...access.outputs.values()].find(o => (o.name || 'MIDI output') === outputName));
			if (!output) throw new Error(`no MIDI output ${outputName}`);
			const inputs = own ? [own] : [...access.inputs.values()];
			const waiting = new Set();	// { match, resolve }
			const link = { onTold: () => {} };
			const listen = e => {
				const r = readReply(e.data) ?? readAnswer(e.data);
				if (!r) return;
				for (const w of waiting) if (w.match(r)) return w.resolve(r);
				if (r.command === C.ask && r.body) link.onTold(numberOf(r), parsed(r.body));
			};
			await Promise.all(inputs.map(i => i.open?.()));	// (a listener alone does not open a port)
			for (const i of inputs) i.addEventListener('midimessage', listen);
			link.close = () => { for (const i of inputs) i.removeEventListener('midimessage', listen); };
			link.ask = async (m, ms = timeout, match = r => r.command === m[4]) => {
				let w;
				const r = await new Promise(resolve => {
					const timer = setTimeout(() => resolve(null), ms);
					w = { match, resolve: r => { clearTimeout(timer); resolve(r); } };
					waiting.add(w);
					output.send(m);
				}).finally(() => waiting.delete(w));
				if (!r) throw Object.assign(new Error(inputs.length
					? `no answer from the Pi on ${outputName} (it must be connected both ways: its answers come back on a MIDI input)`
					: 'no MIDI inputs: the Pi\'s answers cannot be heard'), { silent: true });
				if (r.status)
					throw Object.assign(new Error(message(r.status)), { status: r.status });
				return r;
			};
			link.request = async (number, what, ms) => parsed((await link.ask(askMessage(number, what), ms,
				r => r.command === C.ask && numberOf(r) === number && (!r.body || (parsed(r.body).page ?? what.page) === what.page))).body);
			// (the Pi keeps one text to be read: one asked for waits for the one before)
			let last = Promise.resolve();
			link.text = (...a) => (last = last.catch(() => {}).then(() => text(link.ask, ...a)));
			return link;
		};
		// fn(ask) with a link to outputName, closed after
		async function talk(outputName, fn) {
			const link = await s.connect(outputName);
			try {
				return await fn(link);
			} finally {
				link.close();
			}
		}
		s.send = (outputName, messages, progress = () => {}) => talk(outputName, async ({ ask }) => {
			let last = null;
			for (let n = 0; n < messages.length; n++) {
				last = await ask(messages[n], n === messages.length - 1 ? endTimeout : timeout);
				progress(n + 1, messages.length);
			}
			// (bank 1's first is never a new one: 0 is no place)
			return last?.command === C.end && last.seq ? { bank: Math.floor(last.seq / 128) + 1, number: last.seq % 128 + 1 } : null;
		});
		s.fetch = (outputName, progress) => talk(outputName, link => link.text(What.performance, [], progress));
		async function text(ask, what, more = [], progress = () => {}, kept = {}) {
			const head = (await ask(new Uint8Array([...Header, C.get, what, ...more, 0xF7]), endTimeout)).body;
			if (!head || head.length < 8) throw new Error('the Pi\'s answer was not understood');
			const size = number(head, 3), hash = number(head.subarray(3), 5);
			if (kept.hash === hash && kept.size === size) return kept.text;
			const parts = [];
			let got = 0;
			for (let seq = 0; got < size; seq++) {
				const body = (await ask(new Uint8Array([...Header, C.read, ...num(seq, 2), 0xF7]), timeout)).body;
				const piece = unpack(body.subarray(2));
				if ((body[0] | (body[1] << 7)) !== seq || !piece.length) throw new Error('a piece of what the Pi sent was lost (try again)');
				parts.push(piece);
				got += piece.length;
				progress(Math.min(got, size), size);
			}
			const bytes = new Uint8Array(got);
			let at = 0;
			for (const p of parts) { bytes.set(p, at); at += p.length; }
			if (got !== size || fnv1a(bytes) !== hash) throw new Error('what the Pi sent arrived damaged (try again)');
			return Object.assign(kept, { hash, size, text: new TextDecoder().decode(bytes) }).text;
		}
		return s;
	}

	return { Status, What, MaxName, MaxScriptName, MaxScript: sysex.max_script, MaxPerformance: sysex.max_performance,
		piName, perfMessages, scriptName, scriptMessages, askMessage, readReply, readAnswer, createSender };
}
