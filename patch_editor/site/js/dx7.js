// DX7 files: a voice table (patch.lua's, as the editor's state has it) to
// the DX7's 156 bytes and back, single voice dumps and 32-voice banks.
// The Pi's patch.lua and voices.lua written again (notes/patch_editor_plan.md,
// section 5), the fields and their bytes from the schema; the golden
// vectors (tests/vectors/dx7.json, from patch.lua itself) check that the
// two give the same.
//
//   const d = dx7(schema, { tx81zFreq })    (the schema: schema.js's; its
//                       initVoice and ext are voices.lua's)
//     tx81zFreq(ext)    the engine's frequency of an operator's extension
//                       (ed_tx81z_freq: ed_ext_size bytes): for the DX7
//                       frequency kept of a TX81Z's; without it, the
//                       voice's own is written
//   d.toTable(bytes)    156 bytes as a voice table (no extension: a DX7
//                       file has none)
//   d.fromTable(t)      { bytes (156), ext: true if t has an operator
//                       extension, which a DX7 file leaves out }; what t
//                       leaves out is INIT VOICE's. Throws if a value is
//                       not valid
//   d.initVoice         INIT VOICE's bytes, its operators on
//   d.lost(t)           what a DX7 file of t leaves out: ["OP2: wave W5", ...]
//   d.extBytes(o, t)    an operator's extension as the engine takes it (t:
//                       the voice, for OP1's: its own fields are there)
//                       (schema.ext.size bytes, voices.lua's layout; the edit's
//                       meanings: no tx81z mode is the DX7's frequency),
//                       with its wave's name and parameters for its table:
//                       { bytes, wave, p1, p2 }. Never throws: what is not
//                       valid is the default
//   d.normalize(t, warn)  t as the Pi keeps it (patch.lua's to_table of its
//                       from_table): every byte's field, and each
//                       operator's extension checked and as to_table has
//                       it (only what is not the default; a wave's
//                       parameters all). Throws as from_table refuses;
//                       warn(text), if given, hears of a wave not known
//                       (which plays the sine)
//
// tx81z is the TX81Z's frequencies if its mode is ratio or fixed; "dx7",
// or no mode, the DX7's, as the editor's schema has it. In a file, no
// mode is ratio, as patch.lua has it: normalize reads it so, and a file
// leaves out a tx81z of the DX7's (perffile.js).
//   d.toSysex(bytes, ch)   a single voice dump (163 bytes), channel 1-16
//   d.fromSysex(data)   the 156 bytes of a single voice dump; throws if it
//                       is not one, or a byte is past its range
//   d.bank(data)        the 32 voices of a bank (a 32-voice dump anywhere
//                       in data, or 4096 bare bytes) as tables; throws
//   d.toBank(list, ch)  a 32-voice dump (4104 bytes) of up to 32 tables or
//                       156-byte voices (INIT VOICE for the rest)
//   d.read(data)        a .syx file: { voice: table } or { bank: [tables] }
//   (data and bytes: Uint8Array)
//
//   nearestDX7(mode, x)  tx81z.lua's nearest_dx7: [coarse, fine]

import { at, clamp, given, isTable, put, whole } from './util.js';

export const OpSize = 21, Common = 126, NameOffset = 145, NameSize = 10, OpsOn = 155;
export const VoiceSize = 156, PackedSize = 128, BankSize = 4096, PerBank = 32;

export function checksum(data, first = 0, n = data.length - first) {
	let sum = 0;
	for (let i = first; i < first + n; i++) sum -= data[i];
	return sum & 0x7F;
}

// voices.lua's unpack (a field masked to its width, then held to its
// largest) and pack
export function unpack(packed, offset, maxes) {
	const p = packed.subarray(offset, offset + PackedSize), o = new Uint8Array(VoiceSize);
	for (let op = 0; op < 6; op++) {
		const i = op * 21, j = op * 17;
		for (let k = 0; k <= 10; k++) o[i + k] = p[j + k];
		o[i + 11] = p[j + 11] & 3;
		o[i + 12] = (p[j + 11] >> 2) & 3;
		o[i + 13] = p[j + 12] & 7;
		o[i + 20] = p[j + 12] >> 3;
		o[i + 14] = p[j + 13] & 3;
		o[i + 15] = (p[j + 13] >> 2) & 7;
		o[i + 16] = p[j + 14];
		o[i + 17] = p[j + 15] & 1;
		o[i + 18] = (p[j + 15] >> 1) & 31;
		o[i + 19] = p[j + 16];
	}
	for (let k = 0; k < 8; k++) o[126 + k] = p[102 + k];
	o[134] = p[110] & 31;
	o[135] = p[111] & 7;
	o[136] = (p[111] >> 3) & 1;
	for (let k = 0; k < 4; k++) o[137 + k] = p[112 + k];
	o[141] = p[116] & 1;
	o[142] = (p[116] >> 1) & 7;
	o[143] = p[116] >> 4;
	for (let k = 0; k <= 10; k++) o[144 + k] = p[117 + k];
	o[155] = 0x3F;
	for (let k = 0; k < VoiceSize; k++) if (o[k] > maxes[k]) o[k] = maxes[k];
	return o;
}

export function pack(v) {
	const p = new Uint8Array(PackedSize);
	for (let op = 0; op < 6; op++) {
		const i = op * 21, j = op * 17;
		for (let k = 0; k <= 10; k++) p[j + k] = v[i + k];
		p[j + 11] = (v[i + 11] & 3) | ((v[i + 12] & 3) << 2);
		p[j + 12] = (v[i + 13] & 7) | ((v[i + 20] & 15) << 3);
		p[j + 13] = (v[i + 14] & 3) | ((v[i + 15] & 7) << 2);
		p[j + 14] = v[i + 16];
		p[j + 15] = (v[i + 17] & 1) | ((v[i + 18] & 31) << 1);
		p[j + 16] = v[i + 19];
	}
	for (let k = 0; k <= 8; k++) p[102 + k] = v[126 + k];
	p[111] = (v[135] & 7) | ((v[136] & 1) << 3);
	for (let k = 0; k < 4; k++) p[112 + k] = v[137 + k];
	p[116] = (v[141] & 1) | ((v[142] & 7) << 1) | ((v[143] & 7) << 4);
	for (let k = 0; k <= 10; k++) p[117 + k] = v[144 + k];
	for (let k = 0; k < PackedSize; k++) p[k] &= 0x7F;
	return p;
}

export function nearestDX7(mode, x) {
	if (mode !== 0) {			// 10 ^ (coarse % 4 + fine / 100) Hz
		const k = Math.max(0, Math.min(399, Math.floor(Math.log10(x) * 100 + 0.5)));
		return [Math.floor(k / 100), k % 100];
	}
	// (coarse 0: 0.5) x (1 + fine / 100): for each coarse, the fine
	// nearest in log, either side of x / coarse
	const target = Math.log(x);
	let best = Infinity, bc = 0, bf = 0;
	for (let c = 0; c <= 31; c++) {
		const base = c === 0 ? 0.5 : c;
		const f0 = Math.max(0, Math.min(99, Math.floor((x / base - 1) * 100)));
		for (let f = f0; f <= Math.min(99, f0 + 1); f++) {
			const d = Math.abs(Math.log(base * (1 + f / 100)) - target);
			if (d < best) { best = d; bc = c; bf = f; }
		}
	}
	return [bc, bf];
}

const hex = n => n.toString(16).toUpperCase().padStart(2, '0');

export function dx7(schema, { tx81zFreq } = {}) {
	const S = schema.sections;
	const byteFields = section => [...S[section].values()].filter(f => f.byte !== undefined);
	const opFields = byteFields('op'), voiceFields = byteFields('voice');
	const waveId = new Map([...schema.waves.values()].map(w => [w.name, w.id]));
	const InitVoice = schema.initVoice;
	// the extension's bytes by name; the TX81Z's frequency systems by
	// number (dx7: 0) and its fields past the mode
	const Ext = schema.ext.at, ExtSize = schema.ext.size;
	const systems = S.op.get('tx81z.mode').choices;
	const SystemOf = mode => (given(mode) ? (systems.indexOf(mode) >= 0 ? systems.indexOf(mode) : undefined) : 0);
	const txFields = [...S.op.keys()].filter(p => p.startsWith('tx81z.') && p !== 'tx81z.mode').map(p => p.slice(6));

	// a field's largest byte, and each byte's
	const hi = f => f.type === 'bool' ? 1 : f.type === 'choice' ? f.choices.length - 1 : f.max - f.shift;
	const maxes = new Uint8Array(VoiceSize).fill(127);
	for (let op = 0; op < 6; op++) for (const f of opFields) maxes[op * OpSize + f.byte] = hi(f);
	for (const f of voiceFields) maxes[f.byte] = hi(f);

	// patch.lua's to_byte and from_byte, by the field's type. (A choice
	// but the mode may be its byte, as patch.lua takes it.)
	function toByte(v, f) {
		if (f.type === 'bool') return typeof v === 'boolean' ? +v : null;
		if (f.type === 'choice' && (typeof v === 'string' || f.path === 'mode')) {
			const i = typeof v === 'string' ? f.choices.indexOf(v) : -1;
			return i >= 0 ? i : null;
		}
		if (!Number.isInteger(v)) return null;
		const b = v - f.shift;
		return b >= 0 && b <= hi(f) ? b : null;
	}
	function fromByte(b, f) {
		if (f.type === 'bool') return b !== 0;
		if (f.type === 'choice') return f.choices[b];
		return b + f.shift;
	}

	function toTable(v) {
		const t = { lfo: {}, pitch_eg: { rates: [], levels: [] }, ops: [] };
		for (let op = 1; op <= 6; op++) {
			const base = (6 - op) * OpSize, o = { rates: [], levels: [] };
			for (const f of opFields) put(o, f.path, fromByte(v[base + f.byte], f));
			o.on = (v[OpsOn] & (1 << (6 - op))) !== 0;
			t.ops.push(o);
		}
		for (const f of voiceFields) put(t, f.path, fromByte(v[f.byte], f));
		let name = '';
		for (let k = NameOffset; k < NameOffset + NameSize; k++)
			name += String.fromCharCode(v[k] >= 32 && v[k] < 127 ? v[k] : 32);
		t.name = name.replace(/ +$/, '');
		return t;
	}

	// an operator's extension as patch.lua's op_ext_from_table has it: its
	// fields that make a byte other than 0 (what a DX7 file loses)
	function opExt(o) {
		const out = [];
		if (o.wave !== undefined && waveId.get(o.wave) !== 0) out.push(`wave ${o.wave}`);	// (W1: none)
		if (o.amount_velocity) out.push(`amount velocity ${o.amount_velocity}`);
		if (isTable(o.tx81z) && SystemOf(o.tx81z.mode)) out.push(`TX81Z frequency (${o.tx81z.mode})`);
		if (o.eg_shift !== undefined && o.eg_shift !== egShifts[0]) out.push(`EG shift ${o.eg_shift} dB`);
		if (o.key_curve) out.push(`key curve ${o.key_curve}`);
		return out;
	}
	// the voice's own extension fields (in OP1's bytes), as opExt
	const pegRanges = S.voice.get('pitch_eg_range').values;
	function voiceExt(t) {
		const out = [];
		if (t.random_pitch) out.push(`random pitch ${t.random_pitch}`);
		if (t.pitch_eg_range !== undefined && t.pitch_eg_range !== pegRanges[0]) out.push(`pitch EG range ${t.pitch_eg_range} oct`);
		if (t.pitch_eg_velocity === true) out.push('pitch EG by velocity');
		return out;
	}
	const waveById = new Map([...schema.waves.values()].map(w => [w.id, w]));
	const defaultWave = schema.waves.get(S.op.get('wave').default);
	const egShifts = S.op.get('eg_shift').values;
	const opMax = path => S.op.get(path).max;
	function extBytes(o, t) {
		const b = new Uint8Array(ExtSize);
		if (isTable(t)) {		// (OP1's: the voice's own)
			b[Ext.random_pitch] = clamp(whole(t.random_pitch ?? 0), 0, S.voice.get('random_pitch').max);
			const r = pegRanges.indexOf(t.pitch_eg_range ?? pegRanges[0]);
			b[Ext.pitch_eg_range] = r >= 0 ? r : 0;
			b[Ext.pitch_eg_velocity] = t.pitch_eg_velocity === true ? 1 : 0;
		}
		if (!isTable(o)) return { bytes: b, wave: null };
		const w = (typeof o.wave === 'number' ? waveById.get(o.wave) : schema.waves.get(o.wave)) ?? defaultWave;
		b[Ext.wave] = w.id;
		for (const [i, p] of w.params.entries()) {
			const v = o[p.path] ?? p.default;
			b[(p.slot ?? i + 1) === 1 ? Ext.p1 : Ext.p2] = clamp(whole(v), p.min ?? 0, p.max);
		}
		b[Ext.amount_velocity] = clamp(whole(o.amount_velocity ?? 0), 0, opMax('amount_velocity'));
		const tx = isTable(o.tx81z) ? o.tx81z : null;
		const system = tx ? SystemOf(tx.mode) ?? 0 : 0;
		if (system) {
			b[Ext['tx81z.mode']] = system;
			for (const k of txFields) b[Ext[`tx81z.${k}`]] = clamp(whole(tx[k] ?? 0), 0, opMax(`tx81z.${k}`));
		}
		const shift = egShifts.indexOf(o.eg_shift ?? egShifts[0]);
		b[Ext.eg_shift] = shift >= 0 ? shift : 0;
		b[Ext.key_curve] = clamp(whole(o.key_curve ?? 0), 0, opMax('key_curve'));
		return { bytes: b, wave: w.name, p1: b[Ext.p1], p2: b[Ext.p2] };
	}

	function lost(t) {
		const out = [];
		if (isTable(t)) out.push(...voiceExt(t));
		(Array.isArray(t?.ops) ? t.ops : []).forEach((o, i) => {
			if (isTable(o)) for (const x of opExt(o)) out.push(`OP${i + 1}: ${x}`);
		});
		return out;
	}

	function fromTable(t) {
		if (!isTable(t)) throw new Error('a voice table');
		const v = InitVoice.slice();
		let ext = false;
		const set = (at, value, f, what) => {
			if (value === undefined || value === null) return;
			const b = toByte(value, f);
			if (b === null) throw new Error(`${what}: ${value} is not valid`);
			v[at] = b;
		};
		const lists = (o, what) => {
			for (const l of ['rates', 'levels'])
				if (o[l] !== undefined && o[l] !== null && !isTable(o[l])) throw new Error(`${what}${l}: 4 numbers`);
		};
		const ops = t.ops;
		if (ops !== undefined && ops !== null && !isTable(ops)) throw new Error('ops: a table of operators');
		if (voiceExt(t).length) ext = true;
		for (let op = 1; op <= 6; op++) {
			const o = ops?.[op - 1];
			if (o === undefined || o === null) continue;
			const what = `ops[${op}].`;
			if (!isTable(o)) throw new Error(`${what}: a table`);
			const base = (6 - op) * OpSize;
			lists(o, what);
			for (const f of opFields) set(base + f.byte, at(o, f.path), f, what + f.path);
			if (o.on === false) v[OpsOn] &= ~(1 << (6 - op));
			if (opExt(o).length) ext = true;
			// the DX7 frequency nearest a TX81Z's (tx81z.lua's dx7_of)
			const x = extBytes(o).bytes, system = x[Ext['tx81z.mode']];
			if (system && tx81zFreq) {
				const mode = systems[system] === 'fixed' ? 1 : 0;
				const [c, f] = nearestDX7(mode, tx81zFreq(x));
				v[base + 17] = mode; v[base + 18] = c; v[base + 19] = f;
			}
		}
		if (t.pitch_eg !== undefined && t.pitch_eg !== null) {
			if (!isTable(t.pitch_eg)) throw new Error('pitch_eg: a table');
			lists(t.pitch_eg, 'pitch_eg.');
		}
		for (const f of voiceFields) {
			const group = f.path.split('.')[0];
			if (f.path.includes('.') && t[group] !== undefined && !isTable(t[group])) continue;	// (as patch.lua: ignored)
			set(f.byte, at(t, f.path), f, f.path);
		}
		if (t.name !== undefined && t.name !== null) {
			if (typeof t.name !== 'string') throw new Error('name: text');
			const name = new TextEncoder().encode(t.name);
			for (let k = 0; k < NameSize; k++) {
				const c = k < name.length ? name[k] : 32;
				v[NameOffset + k] = c >= 32 && c < 127 ? c : 32;
			}
		}
		return { bytes: v, ext };
	}

	function toSysex(v, ch = 1) {
		const out = new Uint8Array(163);
		out.set([0xF0, 0x43, (ch - 1) & 15, 0x00, 0x01, 0x1B]);
		out.set(v.subarray(0, OpsOn), 6);
		out[161] = checksum(v, 0, OpsOn);
		out[162] = 0xF7;
		return out;
	}
	function fromSysex(d) {
		if (d.length !== 163) throw new Error('not 163 bytes');
		if (d[0] !== 0xF0 || d[1] !== 0x43 || d[2] > 15 || d[3] !== 0 || d[4] !== 1 || d[5] !== 0x1B)
			throw new Error('not a DX7 single voice dump');
		if (d[161] !== checksum(d, 6, OpsOn)) throw new Error('checksum error');
		const v = new Uint8Array(VoiceSize);
		v.set(d.subarray(6, 6 + OpsOn));
		v[OpsOn] = 0x3F;
		for (let k = 0; k < OpsOn; k++)
			if (v[k] > maxes[k]) throw new Error(`byte ${k} is out of range`);
		return v;
	}
	function bank(d) {
		let offset = -1;
		if (d.length === BankSize) offset = 0;
		else {
			for (let i = 0; i + 5 < d.length; i++)
				if (d[i] === 0xF0 && d[i + 1] === 0x43 && d[i + 2] <= 15 && d[i + 3] === 0x09 && d[i + 4] === 0x20 && d[i + 5] === 0x00) {
					if (d.length >= i + 7 + BankSize) offset = i + 6;
					break;
				}
			if (offset < 0) throw new Error('not a 32-voice dump');
		}
		return Array.from({ length: PerBank }, (_, i) => toTable(unpack(d, offset + i * PackedSize, maxes)));
	}
	function toBank(list, ch = 1) {
		const data = new Uint8Array(BankSize);
		for (let i = 0; i < PerBank; i++) {
			const item = list[i];
			const v = item === undefined || item === null ? InitVoice
				: item instanceof Uint8Array ? item : fromTable(item).bytes;
			data.set(pack(v), i * PackedSize);
		}
		const out = new Uint8Array(BankSize + 8);
		out.set([0xF0, 0x43, (ch - 1) & 15, 0x09, 0x20, 0x00]);
		out.set(data, 6);
		out[BankSize + 6] = checksum(data);
		out[BankSize + 7] = 0xF7;
		return out;
	}
	function read(d) {
		if (d.length === 163 && d[0] === 0xF0) return { voice: toTable(fromSysex(d)) };
		try {
			return { bank: bank(d) };
		} catch {
			throw new Error(d.length === 163 ? 'not a DX7 single voice dump' :
				`not a DX7 voice or bank (${d.length} bytes${d.length ? `, starting ${[...d.subarray(0, 6)].map(hex).join(' ')}` : ''})`);
		}
	}

	// patch.lua's op_ext_from_table (not strict: a field that is no one's
	// is let be), then op_ext_to_table: an operator's extension as the Pi
	// keeps it, or null if it has none
	const paramNames = new Set([...schema.waves.values()].flatMap(w => w.params.map(p => p.path)));
	const wholeIn = (v, lo, hi) => Number.isInteger(v) && v >= lo && v <= hi;
	function extTable(o, what, warn) {
		let w = defaultWave, id = 0;
		if (given(o.wave)) {
			if (typeof o.wave !== 'string' && typeof o.wave !== 'number') throw new Error(`${what}wave: ${o.wave} is not a wave`);
			w = typeof o.wave === 'number' ? waveById.get(o.wave) : schema.waves.get(o.wave);
			if (w) id = w.id;
			else warn?.(`${what}wave: no wave ${o.wave}: the sine`);
		}
		const params = {};
		for (const p of w?.params ?? []) {
			const v = given(o[p.path]) ? o[p.path] : p.default;
			if (!wholeIn(v, p.min ?? 0, p.max)) throw new Error(`${what}${p.path}: ${v} is not valid`);
			params[p.path] = v;
		}
		if (w) for (const k of Object.keys(o))
			if (paramNames.has(k) && !(k in params) && given(o[k])) throw new Error(`${what}${k}: not a parameter of ${w.name}`);
		const out = {};
		let any = false;
		if (id !== 0) { out.wave = w.name; any = true; }
		for (const p of waveById.get(id)?.params ?? []) out[p.path] = Math.max(p.min ?? 0, Math.min(p.max, params[p.path] ?? 0));
		if (given(o.amount_velocity)) {
			if (!wholeIn(o.amount_velocity, 0, opMax('amount_velocity'))) throw new Error(`${what}amount_velocity: ${o.amount_velocity} is not valid`);
			if (o.amount_velocity) { out.amount_velocity = o.amount_velocity; any = true; }
		}
		const tx = o.tx81z;
		if (given(tx)) {
			if (!isTable(tx)) throw new Error(`${what}tx81z: a table`);
			const system = SystemOf(tx.mode);
			if (system === undefined) throw new Error(`${what}tx81z.mode: ${tx.mode} is not ${systems.join(', ')}`);
			const f = {};
			for (const k of txFields) {
				if (given(tx[k]) && !wholeIn(tx[k], 0, opMax(`tx81z.${k}`))) throw new Error(`${what}tx81z.${k}: ${tx[k]} is not valid`);
				f[k] = system && given(tx[k]) ? tx[k] : 0;
			}
			for (const k of Object.keys(tx))
				if (k !== 'mode' && !txFields.includes(k)) throw new Error(`${what}tx81z.${k}: not a field`);
			if (system) {
				const mode = systems[system];
				out.tx81z = { mode, coarse: f.coarse, fine: f.fine };
				if (mode === 'fixed' || f.range) out.tx81z.range = f.range;
				any = true;
			}
		}
		if (given(o.eg_shift)) {
			if (!egShifts.includes(o.eg_shift)) throw new Error(`${what}eg_shift: ${o.eg_shift} is not ${egShifts.join(', ')}`);
			if (o.eg_shift !== egShifts[0]) { out.eg_shift = o.eg_shift; any = true; }
		}
		return any ? out : null;
	}
	function normalize(t, warn) {
		if (isTable(t) && Array.isArray(t.ops))		// (no mode: ratio, as in a file)
			t = { ...t, ops: t.ops.map(o => (isTable(o) && isTable(o.tx81z) && !given(o.tx81z.mode)
				? { ...o, tx81z: { ...o.tx81z, mode: 'ratio' } } : o)) };
		const { bytes } = fromTable(t);
		const n = toTable(bytes);
		for (let op = 1; op <= 6; op++) {
			const o = t.ops?.[op - 1];
			if (!given(o)) continue;
			const x = extTable(o, `ops[${op}].`, warn);
			if (x) Object.assign(n.ops[op - 1], x);
		}
		return n;
	}

	return { initVoice: InitVoice, maxes, toTable, fromTable, lost, extBytes, normalize, toSysex, fromSysex, bank, toBank, read };
}
