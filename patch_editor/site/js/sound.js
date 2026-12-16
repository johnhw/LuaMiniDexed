// sound.js: the edit, as the engine plays it. sync(root) brings the engine
// into step with the edit (the whole of it: a voice picked, a file
// imported, an undo all come the same way): each part is worked out as the
// Pi works it out, and what differs from what the engine was last sent is
// sent, so a drag sends one byte or one parameter at a time.
//
// What the Pi does in Lua is done here, as there:
//   - a TG's settings: synth.lua's bindings (an engine parameter of the
//     setting's name, in its numbers; the delay in hundredths of a ms; the
//     note limits; the responses);
//   - the voice: patch.lua's from_table (dx7.js) and its operators'
//     extension (op_ext_from_table), a table wave's table (waves.lua:
//     waves.js); a change of a few bytes is written while notes play (as a
//     SysEx parameter change), more loads the voice;
//   - the effects: fx.lua's apply (the parameter's number: a choice's
//     index, a switch 0 or 1, a number kept to its range);
//   - notes: midi.lua's routing by MIDI channel ("omni": every channel),
//     the note filter, the velocity range and the velocity response.
//
//   const s = createSound({ schema, DX7, engine, call, tgs })
//     engine     the editor's own instance of the engine (its tables, and
//                the curves for the responses); it plays nothing
//     call(name, ...args)   a call to the engine that plays: args are
//                numbers, typed arrays (copied into its memory, a pointer
//                passed) or null (a null pointer)
//   s.sync(root)                     the engine as the edit says
//   s.noteOn(to, note, velocity)     to: { channel } (1-16), or { tg }: that
//   s.noteOff(to, note)              TG alone, whatever its channel
//   s.silence(set)                   the TGs that play nothing (mute, solo)
//   s.panic()                        every note off, the controllers at rest
//   s.control(to, name, value)       a controller, as midi.lua moves it:
//                                    sustain (0 or 1), mod_wheel (0-127),
//                                    pitch_bend (-8192..8191)
//   s.volume(v)                      the master volume, 0-127 (the Pi's
//                                    sound.master_volume: the gain its square)
//
// A controller goes to the TGs a note to the same place goes to (muted or
// not), and to a TG a note on goes to later, so a TG played after the TG
// shown changed has it too; back at rest it goes to every TG that has it
// otherwise (a sustain let go after another TG was picked).

import { tableSlots } from './waves.js';

const ExtSize = 9;			// (voices.lua's ExtFields)
const Ext = { wave: 0, p1: 1, p2: 2, amountVelocity: 3, system: 4, coarse: 5, fine: 6, range: 7, egShift: 8 };
const Systems = { dx7: 0, ratio: 1, fixed: 2 };
const NameBytes = [145, 155];		// (the name: no reload for it)
const OpsOn = 155;
const LoadOver = 8;			// more bytes changed than this: the voice is loaded
const NotesOff = 4;			// (CSynthEngine::TGControlNotesOff)
const Interp = { step: 0, linear: 1, cubic: 2 };	// (curves.h)
const Rest = { sustain: 0, mod_wheel: 0, pitch_bend: 0 };	// (the controllers ed_panic resets)

const isObject = v => v !== null && typeof v === 'object' && !Array.isArray(v);
function at(o, path) {
	for (const k of path.split('.')) {
		if (!isObject(o) && !Array.isArray(o)) return undefined;
		o = o[k];
	}
	return o;
}
const whole = v => Math.floor((Number(v) || 0) + 0.5);
const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));

export function createSound({ schema, DX7, engine: M, call, tgs }) {
	const S = schema.sections;
	const str = p => (p ? M.UTF8ToString(p) : null);

	// the engine's TG parameters by name (core/tgparam.h)
	const params = new Map();
	for (let id = 0; id < M._ed_tg_param_count(); id++)
		params.set(str(M._ed_tg_param_name(id)), { id, min: M._ed_tg_param_min(id), max: M._ed_tg_param_max(id) });
	// the settings bound to one (synth.lua: a setting of its name), in the engine's numbers
	const bound = [...S.tg.values()].filter(f => params.has(f.path) && f.path !== 'delay');
	const number = (f, v) => {
		if (f.type === 'bool') return v ? 1 : 0;
		if (f.type === 'choice') return Math.max(0, f.choices.indexOf(v));
		return whole(v);
	};

	// the responses: velocity here, the controllers in the engine (its
	// sources in the file's order after velocity)
	const sources = [...S.tg.values()].filter(f => f.type === 'response').map(f => f.path);
	const shapes = new Map((schema.raw.responses ?? []).map(r => [r.name, r]));
	const responseCache = new Map();
	// a response's 128 values (response.lua's interpolate), or null: linear
	function response(name) {
		const shape = shapes.get(name);
		if (!shape) return null;		// (linear, or not one: linear)
		if (responseCache.has(name)) return responseCache.get(name);
		const pts = shape.points, n = pts.length;
		const mem = M._malloc(8 * n);
		pts.forEach(([x, y], i) => { M.HEAPF32[(mem >> 2) + i] = x; M.HEAPF32[(mem >> 2) + n + i] = y; });
		const round = v => clamp(Math.floor(v + 0.5), 0, 127);
		const t = new Uint8Array(128);
		for (let i = 0; i < 128; i++) {
			if (i <= pts[0][0]) t[i] = round(pts[0][1]);
			else if (i >= pts[n - 1][0]) t[i] = round(pts[n - 1][1]);
			else t[i] = round(M._ed_curve_eval(Interp[shape.interp] ?? Interp.linear, n, mem, mem + 4 * n, i));
		}
		M._free(mem);
		responseCache.set(name, t);
		return t;
	}

	// the effects' parameters: [e, p] and how a value becomes its number (fx.lua's to_number)
	const fx = [];
	for (let e = 0; e < M._ed_fx_count(); e++) {
		const section = str(M._ed_fx_section(e));
		for (let p = 0; p < M._ed_fx_param_count(e); p++) {
			const path = `${section}.${str(M._ed_fx_param_name(e, p))}`;
			fx.push({ e, p, path, f: S.effects.get(path), min: M._ed_fx_param_min(e, p), max: M._ed_fx_param_max(e, p) });
		}
	}
	function fxNumber({ f, min, max }, v) {
		if (v === undefined || v === null) v = f.default;
		if (f.type === 'bool') return v === true || v === 1 ? 1 : 0;
		if (f.type === 'choice') {
			const i = f.choices.indexOf(String(v).toLowerCase());
			return i >= 0 ? i : f.choices.indexOf(f.default);
		}
		return typeof v === 'number' && v === v ? clamp(v, min, max) : f.default;
	}

	// an operator's extension: ExtSize bytes (patch.lua's op_ext_from_table,
	// with the edit's meanings: no tx81z mode is the DX7's frequency), and
	// its wave's name and parameters for its table
	const waveById = new Map([...schema.waves.values()].map(w => [w.id, w]));
	const egShifts = S.op.get('eg_shift').values;
	function opExt(o) {
		const b = new Uint8Array(ExtSize);
		if (!isObject(o)) return { bytes: b, wave: null };
		const w = (typeof o.wave === 'number' ? waveById.get(o.wave) : schema.waves.get(o.wave)) ?? schema.waves.get(S.op.get('wave').default);
		b[Ext.wave] = w.id;
		for (const [i, p] of w.params.entries()) {
			const v = o[p.path] ?? p.default;
			b[(p.slot ?? i + 1) === 1 ? Ext.p1 : Ext.p2] = clamp(whole(v), p.min ?? 0, p.max);
		}
		b[Ext.amountVelocity] = clamp(whole(o.amount_velocity ?? 0), 0, 255);
		const tx = isObject(o.tx81z) ? o.tx81z : null;
		const system = tx ? Systems[tx.mode ?? 'dx7'] ?? 0 : 0;
		if (system) {
			b[Ext.system] = system;
			b[Ext.coarse] = whole(tx.coarse ?? 0);
			b[Ext.fine] = whole(tx.fine ?? 0);
			b[Ext.range] = whole(tx.range ?? 0);
		}
		const shift = egShifts.indexOf(o.eg_shift ?? 96);
		b[Ext.egShift] = shift >= 0 ? shift : 0;
		return { bytes: b, wave: w.name, p1: b[Ext.p1], p2: b[Ext.p2] };
	}

	const slots = tableSlots(M._ed_table_slots(), (slot, amps) => {
		const n = amps.length;
		call('ed_wave_table', slot, Float32Array.from(amps), new Float32Array(n), n);
	});

	// what the engine was last sent, each TG's
	const sent = Array.from({ length: tgs }, () => ({
		params: new Map(), voice: null, ext: Array.from({ length: 6 }, () => new Uint8Array(ExtSize)),
		mask: 63, limits: '', responses: new Map(),
	}));
	const fxSent = new Map();
	// how notes go to each TG (midi.lua's, in JavaScript)
	const routes = Array.from({ length: tgs }, () => ({ channel: 'off', every: 1, offset: 0, low: 1, high: 127, velocity: null }));
	let silent = new Set();

	function syncVoice(t, voice) {
		const s = sent[t];
		let built;
		try { built = DX7.fromTable(voice).bytes; } catch { return; }	// (not a voice: as it was)
		const changed = [];
		for (let i = 0; i < OpsOn; i++) if (!s.voice || s.voice[i] !== built[i]) changed.push(i);
		const outsideName = changed.filter(i => i < NameBytes[0] || i >= NameBytes[1]).length;
		if (!s.voice || outsideName > LoadOver) {
			call('ed_load_voice', t, built);		// (every operator on, no extension)
			s.ext.forEach(e => e.fill(0));
			for (let op = 0; op < 6; op++) { slots.release(t, op); call('ed_op_table', t, op, -1); }
			s.mask = 63;
		} else {
			for (const i of changed) call('ed_write_voice', t, i, built[i]);
		}
		s.voice = built;
		// the operators' extension
		for (let op = 0; op < 6; op++) {
			const x = opExt(voice.ops?.[op]);
			if (x.bytes.every((v, i) => v === s.ext[op][i])) continue;
			call('ed_op_ext', t, op, x.bytes);
			call('ed_op_table', t, op, slots.assign(t, op, x.wave, x.p1, x.p2));
			s.ext[op] = x.bytes;
		}
		const mask = built[OpsOn] & 63;
		if (mask !== s.mask) { call('ed_op_mask', t, mask); s.mask = mask; }
	}

	function syncTG(t, tg) {
		const s = sent[t];
		const value = path => at(tg, path) ?? S.tg.get(path)?.default;
		const param = (name, v) => {
			const p = params.get(name);
			v = clamp(v, p.min, p.max);
			if (s.params.get(name) !== v) { call('ed_tg_param', t, p.id, v); s.params.set(name, v); }
		};
		for (const f of bound) param(f.path, number(f, value(f.path)));
		param('delay', Math.round((Number(value('delay_ms')) || 0) * 100));
		const limits = [whole(value('note_low')), whole(value('note_high')), whole(value('note_shift'))];
		if (limits.join() !== s.limits) { call('ed_note_limits', t, ...limits); s.limits = limits.join(); }
		sources.forEach((path, i) => {
			const name = value(path);
			if (i === 0) {
				const v = response(name);
				routes[t].velocity = v && v.map((x, k) => (k > 0 && x < 1 ? 1 : x));	// (a note on stays one)
			} else if (s.responses.get(path) !== name) {
				call('ed_response', t, i - 1, response(name));
				s.responses.set(path, name);
			}
		});
		const r = routes[t];
		const ch = value('channel');
		r.channel = ch === 'omni' || ch === 'off' ? ch : whole(ch);
		r.every = clamp(whole(value('note_filter.every')), 1, 12);
		r.offset = clamp(whole(value('note_filter.offset')), 0, r.every - 1);
		r.low = clamp(whole(value('velocity_low')), 1, 127);
		r.high = clamp(whole(value('velocity_high')), 1, 127);
		if (isObject(tg.voice_data)) syncVoice(t, tg.voice_data);
	}

	function sync(root) {
		for (let t = 0; t < tgs; t++) if (root.tg?.[t]) syncTG(t, root.tg[t]);
		for (const x of fx) {
			const v = fxNumber(x, at(root.effects ?? {}, x.path));
			if (fxSent.get(x.path) !== v) { call('ed_fx_set', x.e, x.p, v); fxSent.set(x.path, v); }
		}
	}

	// ---- notes

	const held = new Map();		// note -> the TGs its note on went to
	function targets(to, all = false) {
		const out = [];
		for (let t = 0; t < tgs; t++) {
			if (silent.has(t) && !all) continue;
			const r = routes[t];
			if (to.tg !== undefined ? to.tg === t : r.channel === 'omni' || r.channel === to.channel) out.push(t);
		}
		return out;
	}
	function noteOn(to, note, velocity) {
		noteOff(to, note);
		const went = [];
		for (const t of targets(to)) {
			const r = routes[t];
			controlsTo(t);
			if (r.every > 1 && note % r.every !== r.offset) continue;
			if (velocity < r.low || velocity > r.high) continue;
			call('ed_keydown', t, note, r.velocity ? r.velocity[velocity] : velocity);
			went.push(t);
		}
		held.set(note, went);
	}
	function noteOff(to, note) {
		for (const t of held.get(note) ?? []) call('ed_keyup', t, note);
		held.delete(note);
	}
	function silence(set) {
		for (const t of set) if (!silent.has(t)) call('ed_control', t, NotesOff, 0);
		silent = new Set(set);
	}
	function panic() {
		held.clear();
		call('ed_panic');
		Object.assign(controls, Rest);
		for (const c of controlsSent) Object.assign(c, Rest);
	}

	// ---- controllers (targets.lua's Controls, midi.lua's pitch bend)

	const controlId = new Map();
	for (let i = 0, p; (p = M._ed_control_name(i)); i++) controlId.set(str(p), i);
	const controls = { ...Rest };
	const controlsSent = Array.from({ length: tgs }, () => ({ ...Rest }));
	function controlTo(t, name) {
		const v = controls[name];
		if (controlsSent[t][name] === v) return;
		if (name === 'pitch_bend') call('ed_tg_param', t, params.get('pitch_bend').id, v);
		else {
			call('ed_control', t, controlId.get(name), v);
			if (name === 'mod_wheel') call('ed_control', t, controlId.get('refresh'), 0);	// (the voice follows it)
		}
		controlsSent[t][name] = v;
	}
	function controlsTo(t) {
		for (const name in controls) controlTo(t, name);
	}
	function control(to, name, value) {
		if (!(name in Rest)) return;
		const v = name === 'sustain' ? (value ? 1 : 0)
			: name === 'pitch_bend' ? clamp(whole(value), -8192, 8191) : clamp(whole(value), 0, 127);
		controls[name] = v;
		const now = new Set(targets(to, true));
		for (let t = 0; t < tgs; t++) if (now.has(t) || v === Rest[name]) controlTo(t, name);
	}
	function volume(v) {
		call('ed_master_volume', clamp(Number(v) || 0, 0, 127) / 127);
	}

	return { sync, noteOn, noteOff, silence, panic, control, volume, response, routes };
}
