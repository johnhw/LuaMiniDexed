// voicelibrary.js: a library of DX7 voices to look through: .syx files of any name (banks, single voices,
// several of either) and zips of them, as the Pi's (src/lua/library.lua). A voice is found by the
// words in its name and in those of its file and folders. Nothing of it is in the edit; the
// files are kept by the browser (createStore).
//
//   await unzip(bytes)        a zip's files: [{ name (with its folders), bytes }]; throws if it is not one
//   voicesIn(bytes)           the voices in a .syx: [{ name, packed (128 bytes) or data (155) }]
//   const L = createVoiceLibrary({ unpack })
//     await L.add(name, bytes, damaged)   a .syx or a .zip, in place of one of that name: how many voices
//                             came. damaged: a list, which gets the names of a zip's files that could not be read
//     L.nameFor(name, bytes)  the name to add a file by: its own, or "bank (2).syx" if another file has that
//     L.remove(name)          a file added goes, with its voices; L.files: [{ name, voices, hash }]
//     L.count                 the voices, each place of a bank; L.sounds: those that differ
//     L.find(text, most)      { found: [id], total }: every word of text, in any case and order: those whose
//                             name alone has them all first; each sound once, blank places left out
//     L.name(id), L.where(id) its name; its file, and which voice of it
//     L.bytes(id)             its 156 bytes
//   const S = createStore()   the files kept (IndexedDB): await S.all(), S.put(name, bytes), S.remove(name)

export const Bank = 4096, Packed = 128, Single = 155, NameSize = 10;
const Init = 'INIT VOICE';

export async function unzip(bytes) {
	const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
	let end = -1;
	for (let i = bytes.length - 22; i >= 0 && i > bytes.length - 22 - 65536; i--) if (v.getUint32(i, true) === 0x06054b50) { end = i; break; }
	if (end < 0) throw new Error('not a zip file');
	const out = [], text = new TextDecoder(), count = v.getUint16(end + 10, true);
	let at = v.getUint32(end + 16, true);
	for (let i = 0; i < count; i++) {
		if (at + 46 > bytes.length || v.getUint32(at, true) !== 0x02014b50) throw new Error('a damaged zip file');
		const flags = v.getUint16(at + 8, true), method = v.getUint16(at + 10, true), size = v.getUint32(at + 20, true);
		const [n, extra, comment] = [28, 30, 32].map(o => v.getUint16(at + o, true)), local = v.getUint32(at + 42, true);
		const name = text.decode(bytes.subarray(at + 46, at + 46 + n));
		at += 46 + n + extra + comment;
		if (name.endsWith('/') || flags & 1 || (method !== 0 && method !== 8)) continue;	// (a folder; locked; another packing)
		if (local + 30 > bytes.length) throw new Error('a damaged zip file');
		const from = local + 30 + v.getUint16(local + 26, true) + v.getUint16(local + 28, true);
		out.push({ name, method, data: bytes.subarray(from, from + size) });
	}
	return out;
}
// (only what is wanted of it is unpacked)
async function unpacked({ method, data }) {
	if (method === 0) return data;
	const stream = new Blob([data]).stream().pipeThrough(new DecompressionStream('deflate-raw'));
	return new Uint8Array(await new Response(stream).arrayBuffer());
}

const nameAt = (d, at) => Array.from(d.subarray(at, at + NameSize), c => (c >= 32 && c < 127 ? String.fromCharCode(c) : ' ')).join('').trimEnd();
export function voicesIn(d) {
	const out = [];
	const bank = at => {
		for (let k = 0; k < Bank / Packed; k++) {
			const packed = d.subarray(at + k * Packed, at + (k + 1) * Packed);
			out.push({ name: nameAt(packed, 118), packed });
		}
	};
	for (let i = 0; i + 6 <= d.length;) {
		if (d[i] === 0xF0 && d[i + 1] === 0x43 && d[i + 2] < 16) {
			if (d[i + 3] === 9 && d[i + 4] === 0x20 && d[i + 5] === 0 && i + 6 + Bank <= d.length) { bank(i + 6); i += 6 + Bank; continue; }
			if (d[i + 3] === 0 && d[i + 4] === 1 && d[i + 5] === 0x1B && i + 6 + Single <= d.length) {
				const data = d.subarray(i + 6, i + 6 + Single);
				out.push({ name: nameAt(data, 145), data });
				i += 6 + Single;
				continue;
			}
		}
		i++;
	}
	if (!out.length && d.length === Bank) bank(0);
	return out;
}

// A number for a sound: two hashes of its bytes but the name (52 bits)
function soundOf(d, n) {
	let a = 2166136261, b = 5381;
	for (let i = 0; i < n; i++) { a = Math.imul(a ^ d[i], 16777619); b = Math.imul(b, 33) ^ d[i]; }
	return (a >>> 0) * 1048576 + (b >>> 12);
}

export function createVoiceLibrary({ unpack }) {
	let voices = [];			// { name, low (its name in small letters), file, k, blank, sound, bytes }
	const files = [];			// { name, voices, hash (of its bytes) }
	const add1 = (added, path, d) => {
		const file = { path, low: path.toLowerCase(), added };
		for (const [k, v] of voicesIn(d).entries()) {
			const whole = unpack(v.packed ?? v.data);	// (so a single dump and a bank's voice are the same sound)
			voices.push({ name: v.name, low: v.name.toLowerCase(), file, k: k + 1, sound: soundOf(whole, 145), bytes: whole,
				blank: v.name === '' || v.name === Init });
		}
	};
	const L = {
		files,
		get count() { return voices.length; },
		get sounds() { return new Set(voices.map(v => v.sound)).size; },
		nameFor(name, bytes) {
			const hash = soundOf(bytes, bytes.length);
			for (let n = 1; ; n++) {
				const as = n === 1 ? name : name.replace(/(\.[^.]*)?$/, ` (${n})$1`);
				const there = files.find(f => f.name === as);
				if (!there || there.hash === hash) return as;
			}
		},
		async add(name, bytes, damaged = []) {
			L.remove(name);
			const before = voices.length;
			if (bytes[0] === 0x50 && bytes[1] === 0x4B) {
				for (const f of await unzip(bytes)) {
					if (!/\.syx$/i.test(f.name)) continue;
					let d;
					try { d = await unpacked(f); } catch { damaged.push(f.name); continue; }
					add1(name, `${name.replace(/\.zip$/i, '')}/${f.name}`, d);
				}
			} else add1(name, name, bytes);
			const n = voices.length - before;
			if (n) files.push({ name, voices: n, hash: soundOf(bytes, bytes.length) });
			return n;
		},
		remove(name) {
			voices = voices.filter(v => v.file.added !== name);
			const i = files.findIndex(f => f.name === name);
			if (i >= 0) files.splice(i, 1);
		},
		find(text, most = 300) {
			const words = text.toLowerCase().split(/\s+/).filter(Boolean);
			const near = [], far = [], seen = new Set();
			for (const byName of [true, false]) {
				voices.forEach((v, id) => {
					if (v.blank || seen.has(v.sound)) return;
					if (!words.every(w => v.low.includes(w) || (!byName && v.file.low.includes(w)))) return;
					seen.add(v.sound);
					(byName ? near : far).push(id);
				});
			}
			const all = near.concat(far);
			return { found: all.slice(0, most), total: all.length };
		},
		name: id => voices[id].name,
		where: id => `${voices[id].file.path.replace(/\.syx$/i, '')}, ${voices[id].k}`,
		bytes: id => voices[id].bytes,
	};
	return L;
}

const wait = q => new Promise((resolve, reject) => { q.onsuccess = () => resolve(q.result); q.onerror = () => reject(q.error); });
export function createStore(name = 'minidexed-library') {
	let db = null;
	const files = async mode => {
		if (!db) {
			const q = indexedDB.open(name, 1);
			q.onupgradeneeded = () => q.result.createObjectStore('files');
			db = await wait(q);
		}
		return db.transaction('files', mode).objectStore('files');
	};
	return {
		async all() {
			const s = await files('readonly');
			const [names, bytes] = await Promise.all([wait(s.getAllKeys()), wait(s.getAll())]);
			return names.map((n, i) => ({ name: n, bytes: bytes[i] }));
		},
		async put(n, bytes) { await wait((await files('readwrite')).put(bytes, n)); },
		async remove(n) { await wait((await files('readwrite')).delete(n)); },
	};
}
