// The editor's files: a performance or a TG as JSON, the Pi's performance
// file's table (perffile.lua) with three fields first (format, kind,
// version), as docs/editor_format.md describes and the Pi's perfjson.lua
// reads and writes. Read as the Pi reads them: each value checked as
// perffile.lua checks it (a bad one warned of, and its default used; a
// number past its range kept to it), each voice as the Pi keeps it
// (dx7.js normalize), each effect's parameter as fx.lua takes it
// (schema.js fxNumber). The warnings are worded as the Pi's ("tg[2].pan
// (kept to its range)"). The golden vectors (tests/vectors/dx7.json)
// check that the two read TGs the same. A performance is written with
// every effect's parameter: one left out would be the Pi's settings'.
//
//   const f = perfFiles(schema, DX7, { tgs: 8 })
//   f.fullTG(file)          a TG of the edit: every setting, the file's
//                           over the defaults
//   f.editOf(perf)          the edit, from a performance file's table
//   f.text(kind, body)      a file's text: kind "performance" (body: the
//                           edit) or "tg" (body: a TG of it)
//   f.read(text, kind)      { value: the edit (or a TG of it), warnings,
//                           note }; throws if the text is not a file of
//                           kind. note: what else to say of it, or '':
//                           the TGs past the editor's that play
//   f.checkTG(tg, where)    { tg: a file's TG, checked, as the Pi exports
//                           it (perfjson.tg: what is not the default, the
//                           voice a table), warnings }

import { fxNumber, fxValue } from './schema.js';
import { at, equal, given, isObject, isTable, leaves, plain, put } from './util.js';

export const Format = 'minidexed', FormatVersion = 1;
const Kinds = { performance: 'a performance', tg: 'a TG' };
// a TG's settings that a voice table in voice_data replaces
const VoiceKeys = new Set(['bank', 'voice', 'voice_data', 'ops', 'ops_on']);


export function perfFiles(schema, DX7, { tgs = 8 } = {}) {
	const S = schema.sections;
	const known = new Set([...S.tg.keys(), ...S.performance.keys()]);	// (perffile's by_path)
	const waveNames = new Set([...schema.waves.values()].flatMap(w => w.params.map(p => p.path)));
	// the extension's keys (tx81z.mode: tx81z), an operator's and the
	// voice's own, and the waves' parameters
	const ExtKeys = new Set([...Object.keys(schema.ext.at).map(k => k.split('.')[0]), ...waveNames]);
	const noExt = o => Object.fromEntries(Object.entries(o).filter(([k]) => !ExtKeys.has(k)));

	// perffile.lua's check (kinds.lua's): [value, kept to its range], or
	// null if it is not one
	function check(f, v) {
		const range = x => (f.min !== undefined && x < f.min ? [f.min, true]
			: f.max !== undefined && x > f.max ? [f.max, true] : [x, false]);
		switch (f.type) {
		case 'number': case 'voice': return Number.isInteger(v) ? range(v) : null;
		case 'real': return typeof v === 'number' && Number.isFinite(v) ? range(v) : null;
		case 'bool': return typeof v === 'boolean' ? [v, false] : null;
		case 'string': return typeof v === 'string' ? [v, false] : null;
		case 'choice': case 'channel': {
			const x = typeof v === 'string' ? v.toLowerCase() : v;
			return f.choices.includes(x) ? [x, false] : null;
		}
		case 'response': return typeof v === 'string' || isTable(v) ? [v, false] : null;
		case 'ops': {
			if (!isObject(v) && !Array.isArray(v)) return null;
			if (Array.isArray(v) ? v.length > 6 : !Object.keys(v).every(k => /^[1-6]$/.test(k))) return null;
			try { DX7.normalize({ ops: opsList(v) }); } catch { return null; }
			return [v, false];
		}
		}
		return null;
	}
	// a TG's ops ({ "3": { wave: "W5" } }, as patch.ops_from_ext has it; or
	// a list, from OP1) as a voice table's list of six
	const opsList = ops => Array.from({ length: 6 }, (_, i) => (Array.isArray(ops) ? ops[i] : ops[i + 1]) ?? null);

	// One setting of a file: its value, checked, or undefined (the default);
	// warnings as perffile.lua's get
	function setting(file, f, warnings, where) {
		const v = at(file, f.path);
		if (!given(v)) return undefined;
		const c = check(f, v);
		if (!c) { warnings.push(where + f.path); return undefined; }
		if (c[1]) warnings.push(`${where}${f.path} (kept to its range)`);
		return c[0];
	}

	// A file's voice_data as the Pi keeps it (a voice table), or null
	function voiceOf(file, warnings, where) {
		const v = file.voice_data;
		const warn = text => warnings.push(`${where}voice_data: ${text}`);
		const ops = isTable(file.ops) && Object.keys(file.ops).length ? file.ops : null;
		const on = Number.isInteger(file.ops_on) && file.ops_on >= 0 && file.ops_on <= 63 ? file.ops_on : null;
		let t;
		if (isObject(v)) {
			t = structuredClone(v);
			if (Array.isArray(t.ops))	// (an operator left as it is: [] from Lua's {})
				t.ops = t.ops.map(o => (Array.isArray(o) && !o.length ? {} : o));
			if (ops) {	// (perffile.parse: ops's extension, not the voice's)
				warn('its operators\' extension is ignored (ops has one)');
				t = noExt(t);
				if (Array.isArray(t.ops)) t.ops = t.ops.map(o => (isObject(o) ? noExt(o) : o));
			}
		} else if (typeof v === 'string' && v !== '') {
			const bytes = v.trim().split(/\s+/);
			if (bytes.length !== 156 || !bytes.every(b => /^[0-9a-fA-F]{2}$/.test(b))) {
				warnings.push(`${where}voice_data`);	// (the Pi says so as it plays it)
				return null;
			}
			t = DX7.toTable(Uint8Array.from(bytes, b => parseInt(b, 16)));
			for (const o of t.ops) o.on = true;
		} else {
			if (given(v) && v !== '') warnings.push(`${where}voice_data`);
			return null;
		}
		if (ops && Array.isArray(t.ops))
			opsList(ops).forEach((x, i) => { if (isObject(x) && isObject(t.ops[i])) Object.assign(t.ops[i], x); });
		if (on !== null && Array.isArray(t.ops))
			t.ops.forEach((o, i) => { if (isObject(o)) o.on = (on & (1 << (5 - i))) !== 0; });
		try {
			return DX7.normalize(t, warn);
		} catch (e) {
			warn(e.message);
			return null;
		}
	}

	// perffile.lua's unknown: the settings a TG's table has that are not
	// settings
	function unknown(file, warnings, where) {
		for (const [k, v] of Object.entries(file)) {
			if (isObject(v) && k !== 'voice_data' && k !== 'ops') {
				for (const k2 of Object.keys(v))
					if (!known.has(`${k}.${k2}`)) warnings.push(`${where}${k}.${k2} (not a setting)`);
			} else if (!known.has(k)) warnings.push(`${where}${k} (not a setting)`);
		}
	}

	function checkTG(file, where = '') {
		const warnings = [];
		file = isObject(file) ? file : {};
		if (typeof file.compressor === 'boolean')	// an older file's: on or off
			file = { ...file, compressor: { enabled: file.compressor } };
		const voice = voiceOf(file, warnings, where);
		const tg = {};
		for (const f of S.tg.values()) {
			if (f.path === 'voice_data') continue;
			const v = setting(file, f, warnings, where);
			if (v !== undefined && !equal(v, f.default) && !(voice && VoiceKeys.has(f.path))) put(tg, f.path, v);
		}
		unknown(file, warnings, where);
		if (voice) tg.voice_data = voice;
		return { tg, warnings };
	}

	// the effects: each a parameter of the engine's, read as fx.lua's apply
	// reads it (a number past its range kept to it, unsaid), as a file has
	// it; warned of as performance.lua's Sections warn
	function checkEffects(effects, warnings) {
		const out = {};
		if (!isObject(effects)) return out;
		for (const [path, v] of leaves(effects, '', { lists: false })) {
			const f = S.effects.get(path);
			const n = f ? fxNumber(f, v) : null;
			if (n === null) warnings.push(`effects.${path}: not an effect parameter, or not a value of it: ignored`);
			else put(out, path, fxValue(f, n));
		}
		return out;
	}

	// ---- the edit

	function fullTG(file = {}) {
		const tg = {};
		for (const f of S.tg.values()) {
			if (f.path === 'voice_data') continue;
			put(tg, f.path, structuredClone(f.default));
		}
		const merge = (to, from) => {
			for (const [k, v] of Object.entries(from))
				if (isObject(v) && isObject(to[k])) merge(to[k], v);
				else to[k] = structuredClone(v);
		};
		merge(tg, file);
		return tg;
	}
	// The edit, from a performance file's table (effects and the
	// performance's own settings as the file has them: what it leaves out
	// has its default). What the editor does not edit is carried as it is:
	// the sections it does not know (mod, scripts), and the TGs past its
	// own, as the edit's more_tgs.
	const FileKeys = new Set(['format', 'kind', 'version']);
	function editOf(perf) {
		const edit = { name: String(perf.name ?? 'Untitled'), effects: structuredClone(perf.effects ?? {}), tg: [] };
		for (const f of S.performance.values()) {
			const v = at(perf, f.path);
			put(edit, f.path, structuredClone(given(v) ? v : f.default));
		}
		for (let t = 0; t < tgs; t++) edit.tg.push(fullTG(perf.tg?.[t]));
		if (perf.tg?.length > tgs) edit.more_tgs = structuredClone(perf.tg.slice(tgs));
		for (const [k, v] of Object.entries(perf))
			if (!(k in edit) && !FileKeys.has(k)) edit[k] = structuredClone(v);
		return edit;
	}

	// ---- writing

	// A voice of the edit as a file has it: no tx81z of the DX7's (patch.lua
	// takes one with no mode as ratio), no parameter of a wave not chosen,
	// then as the Pi keeps it
	function fileVoice(v) {
		if (!isObject(v)) return v;
		v = plain(v);
		for (const o of Array.isArray(v.ops) ? v.ops : []) {
			if (!isObject(o)) continue;
			if (isTable(o.tx81z) && !['ratio', 'fixed'].includes(o.tx81z.mode)) delete o.tx81z;
			const w = schema.waves.get(o.wave) ?? schema.waves.get(S.op.get('wave').default);
			const mine = new Set(w?.params.map(p => p.path) ?? []);
			for (const k of Object.keys(o)) if (waveNames.has(k) && !mine.has(k)) delete o[k];
		}
		try { return DX7.normalize(v); } catch { return v; }
	}
	// A TG of the edit as a file has it: every setting but those its voice
	// table replaces, and no empty tables
	function fileTG(tg) {
		const out = {};
		for (const [k, v] of Object.entries(plain(tg ?? {}))) {
			if (VoiceKeys.has(k) && isObject(tg.voice_data)) continue;
			if (isObject(v) && !Object.keys(v).length) continue;
			out[k] = v;
		}
		if (isObject(tg?.voice_data)) out.voice_data = fileVoice(tg.voice_data);
		return out;
	}
	// drops the empty tables (what the edit makes as it is edited)
	function tidy(o) {
		if (!isTable(o)) return o;
		for (const [k, x] of Object.entries(o)) {
			tidy(x);
			if (isObject(x) && !Object.keys(x).length && !Array.isArray(o)) delete o[k];
		}
		return o;
	}
	// (a performance: every effect's parameter, as every TG's setting, the
	// default for what the edit has not: else the Pi would play its own
	// settings' value for it)
	function text(kind, body) {
		body = plain(body ?? {});
		if (kind === 'performance') {
			const effects = body.effects ?? {};
			for (const f of S.effects.values()) put(effects, f.path, at(effects, f.path) ?? f.default);
			body.effects = effects;
		}
		const out = kind === 'tg' ? fileTG(body) : {
			...tidy({ ...body, tg: undefined, more_tgs: undefined }),
			tg: [...(body.tg ?? []).map(fileTG), ...(body.more_tgs ?? [])] };
		const name = kind === 'performance' ? { name: out.name } : {};	// (first: what a reader looks for)
		return JSON.stringify({ format: Format, kind, version: FormatVersion, ...name, ...out }, null, '\t') + '\n';
	}

	// ---- reading

	function read(textIn, kind) {
		let data;
		try { data = JSON.parse(textIn); } catch { throw new Error('not JSON'); }
		if (!isObject(data) || data.format !== Format) throw new Error('not a MiniDexed file');
		if (data.kind !== kind) {
			throw new Error(`${Kinds[data.kind] ?? `a ${data.kind}`} file, not ${Kinds[kind]}` +
				(data.kind === 'tg' ? ': import it on a TG\'s tab' : data.kind === 'performance' ? ': import it with the performance\'s Import' : ''));
		}
		if (typeof data.version !== 'number' || data.version > FormatVersion)
			throw new Error(`of version ${data.version}, newer than this editor reads`);
		const { format, kind: k, version, ...body } = data;
		if (kind === 'tg') {
			const { tg, warnings } = checkTG(body);
			return { value: fullTG(tg), warnings, note: '' };
		}
		const warnings = [];
		const list = Array.isArray(body.tg) ? body.tg : [];
		const tg = [];
		for (let t = 0; t < tgs; t++) {
			const c = checkTG(list[t], `tg[${t + 1}].`);
			warnings.push(...c.warnings);
			if (!c.tg.voice_data) {		// (the Pi would play the bank's)
				if (isObject(list[t])) warnings.push(`tg[${t + 1}].voice_data: none: INIT VOICE`);
				c.tg.voice_data = DX7.toTable(DX7.initVoice);
			}
			tg.push(c.tg);
		}
		const more = list.slice(tgs), ch = S.tg.get('channel');
		const heard = more.flatMap((t, i) => ((check(ch, t?.channel)?.[0] ?? ch.default) !== 'off' ? [tgs + 1 + i] : []));
		const note = heard.length ? `The editor has ${tgs} TGs: TG ${heard.join(', ')} ${heard.length > 1 ? 'are' : 'is'} not shown or played here, but kept as in the file, and exported and sent with the rest.` : '';
		const own = {};
		for (const f of S.performance.values()) {
			const v = setting(body, f, warnings, '');
			if (v !== undefined) put(own, f.path, v);
		}
		for (const f of S.performance.values()) delete body[f.path.split('.')[0]];
		Object.assign(body, own);
		body.effects = checkEffects(body.effects, warnings);
		return { value: editOf({ ...body, tg: [...tg, ...more] }), warnings, note };
	}

	return { fullTG, editOf, text, read, checkTG };
}
