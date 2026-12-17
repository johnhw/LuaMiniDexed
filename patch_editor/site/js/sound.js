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
//   s.noteOff(to, note)              TG alone, whatever its channel; and
//                                    source, what plays (below)
//   s.silence(set)                   the TGs that play nothing (mute, solo)
//   s.panic()                        every note off, the controllers at rest
//   s.control(to, name, value)       a controller, as midi.lua moves it:
//                                    sustain, sostenuto, hold (switches:
//                                    0 or 1), mod_wheel, breath_control,
//                                    foot_control, aftertouch, expression
//                                    (0-127), pitch_bend (-8192..8191)
//   s.notesOff(to, sound)            a source's notes let go (All Notes
//                                    Off); sound: cut off too (All Sound Off)
//   s.resetControllers(to)           a source's controllers at rest (Reset
//                                    All Controllers)
//   s.release(prefix)                every source whose name starts with
//                                    prefix: its notes let go, its
//                                    controllers at rest (a player stopped)
//   s.volume(v)                      the master volume, 0-127 (the Pi's
//                                    sound.master_volume: the gain its square)
//
// A source is what plays: to.source, a name ("midi:3", MIDI in on channel
// 3; "file:1", a MIDI file's channel 1), or none: the PC keyboard and the
// header's controllers. Each source has its own notes and controllers, so
// two channels can hold the same key. A note off goes to where its
// source's note on went.
//
// A controller goes to the TGs a note to the same place goes to (muted or
// not). The PC keyboard's (no source) also go to a TG a note on goes to
// later, so a TG played after the TG shown changed has them too. Back at
// rest, a controller also goes to every TG that has it from the same
// source (a sustain let go after another TG was picked, or after a TG's
// channel changed).

import { tableSlots, MaxHarmonics } from './waves.js';
import { Ext } from './dx7.js';
import { at, clamp, isObject, whole } from './util.js';

const NameBytes = [145, 155];		// (the name: no reload for it)
const OpsOn = 155;
const LoadOver = 8;			// more bytes changed than this: the voice is loaded
const Interp = { step: 0, linear: 1, cubic: 2 };	// (curves.h)
// the controllers, at rest (those ed_panic resets: CSynthEngine::ResetControllers)
const Rest = { sustain: 0, sostenuto: 0, hold: 0, mod_wheel: 0, breath_control: 0, foot_control: 0,
	aftertouch: 0, expression: 127, pitch_bend: 0 };
const Switches = new Set(['sustain', 'sostenuto', 'hold']);
const Params = new Set(['pitch_bend', 'expression']);		// (engine parameters, not controls)

export function createSound({ schema, DX7, engine: M, call, tgs }) {
	const S = schema.sections;
	const str = p => (p ? M.UTF8ToString(p) : null);
	if (M._ed_ext_size() !== Ext.size || M._ed_max_harmonics() < MaxHarmonics)
		throw new Error('the engine is not the one dx7.js and waves.js were written for (its extension size, its harmonics)');
	// the engine's TG controls by name (CSynthEngine::GetTGControlName)
	const controlId = new Map();
	for (let i = 0, p; (p = M._ed_control_name(i)); i++) controlId.set(str(p), i);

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

	const slots = tableSlots(M._ed_table_slots(), (slot, amps) => {
		const n = amps.length;
		call('ed_wave_table', slot, Float32Array.from(amps), new Float32Array(n), n);
	});

	// what the engine was last sent, each TG's
	const sent = Array.from({ length: tgs }, () => ({
		params: new Map(), voice: null, ext: Array.from({ length: 6 }, () => new Uint8Array(Ext.size)),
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
			const x = DX7.extBytes(voice.ops?.[op]);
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

	// ---- the sources: each one's notes and controllers

	const players = new Map();	// source name ('' the PC keyboard) -> { name, follow, controls }
	function player(to) {
		const name = to.source ?? '';
		let p = players.get(name);
		if (!p) players.set(name, p = { name, follow: to.source === undefined, controls: { ...Rest } });
		return p;
	}

	// ---- notes

	const held = new Map();		// source and note -> the TGs its note on went to
	const key = (p, note) => `${p.name}\n${note}`;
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
		const p = player(to);
		noteOff(to, note);
		const went = [];
		for (const t of targets(to)) {
			const r = routes[t];
			if (p.follow) controlsTo(t, p);
			if (r.every > 1 && note % r.every !== r.offset) continue;
			if (velocity < r.low || velocity > r.high) continue;
			call('ed_keydown', t, note, r.velocity ? r.velocity[velocity] : velocity);
			went.push(t);
		}
		held.set(key(p, note), went);
	}
	function noteOff(to, note) {
		const k = key(player(to), note);
		for (const t of held.get(k) ?? []) call('ed_keyup', t, note);
		held.delete(k);
	}
	function heldBy(p) {
		const prefix = `${p.name}\n`;
		return [...held.keys()].filter(k => k.startsWith(prefix));
	}
	function notesOff(to, sound = false) {
		const p = player(to);
		const tgsHeld = new Set();
		for (const k of heldBy(p)) {
			const note = +k.slice(p.name.length + 1);
			for (const t of held.get(k)) { call('ed_keyup', t, note); tgsHeld.add(t); }
			held.delete(k);
		}
		if (sound) for (const t of new Set([...tgsHeld, ...targets(to, true)])) call('ed_control', t, controlId.get('notes_off'), 0);
	}
	function silence(set) {
		for (const t of set) if (!silent.has(t)) call('ed_control', t, controlId.get('notes_off'), 0);
		silent = new Set(set);
	}
	function panic() {
		held.clear();
		call('ed_panic');
		for (const p of players.values()) p.controls = { ...Rest };
		for (const c of controlsSent) for (const name in Rest) c[name] = { v: Rest[name], from: '' };
	}

	// ---- controllers (targets.lua's Controls, midi.lua's pitch bend and
	// aftertouch)

	// what each TG was last sent: [name] = { v, from: the source's name }
	const controlsSent = Array.from({ length: tgs }, () =>
		Object.fromEntries(Object.entries(Rest).map(([n, v]) => [n, { v, from: '' }])));
	function controlTo(t, name, p) {
		const v = p.controls[name];
		const sent = controlsSent[t][name];
		if (sent.v === v) { sent.from = p.name; return; }
		if (Params.has(name)) call('ed_tg_param', t, params.get(name).id, v);
		else {
			call('ed_control', t, controlId.get(name), v);
			if (!Switches.has(name)) call('ed_control', t, controlId.get('refresh'), 0);	// (the voice follows it)
		}
		controlsSent[t][name] = { v, from: p.name };
	}
	function controlsTo(t, p) {
		for (const name in p.controls) controlTo(t, name, p);
	}
	function control(to, name, value) {
		if (!(name in Rest)) return;
		const p = player(to);
		const v = Switches.has(name) ? (value ? 1 : 0)
			: name === 'pitch_bend' ? clamp(whole(value), -8192, 8191) : clamp(whole(value), 0, 127);
		p.controls[name] = v;
		const now = new Set(targets(to, true));
		for (let t = 0; t < tgs; t++)
			if (now.has(t) || (v === Rest[name] && controlsSent[t][name].from === p.name)) controlTo(t, name, p);
	}
	function resetControllers(to) {
		for (const name in Rest) control(to, name, Rest[name]);
	}
	function release(prefix) {
		for (const p of [...players.values()]) {
			if (!p.name.startsWith(prefix)) continue;
			notesOff({ source: p.name });
			for (const name in Rest) {
				p.controls[name] = Rest[name];
				for (let t = 0; t < tgs; t++) if (controlsSent[t][name].from === p.name) controlTo(t, name, p);
			}
		}
	}
	function volume(v) {
		call('ed_master_volume', clamp(Number(v) || 0, 0, 127) / 127);
	}

	return { sync, noteOn, noteOff, notesOff, silence, panic, control, resetControllers, release, volume, response, routes };
}
