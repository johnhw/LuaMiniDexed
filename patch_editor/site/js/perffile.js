// The editor's files: a performance or a TG as JSON, the Pi's performance
// file's table (perffile.lua) with three fields first (format, kind,
// version), as docs/editor_format.md describes and the Pi's perfjson.lua
// reads and writes. Read as the Pi reads them: each value checked as
// perffile.lua checks it (a bad one warned of, and its default used; a
// number past its range kept to it), each voice as the Pi keeps it
// (each synth core's voiceOf: core/core.js), each effect's parameter as fx.lua takes it
// (schema.js fxNumber). The warnings are worded as the Pi's ("tg[2].pan
// (kept to its range)"). The golden vectors (tests/vectors/dx7.json)
// check that the two read TGs the same. A performance is written with
// every effect's parameter: one left out would be the Pi's settings'.
//
// A TG of the edit has its voice in voice_data, whichever synth plays it; in a
// file, a synth but the DX7 has it in its own table (core.NAME.voice_data). The
// voices that a TG had on other synths are the edit's alone (sounds.NAME).
//
//   const f = perfFiles(schema, cores, { tgs: 8 })   cores: core/core.js's
//   f.fullTG(file)          a TG of the edit: every setting, the file's
//                           over the defaults
//   f.editOf(perf)          the edit, from a performance file's table
//   f.text(kind, body)      a file's text: kind "performance" (body: the
//                           edit) or "tg" (body: a TG of it)
//   f.read(text, kind)      { value: the edit (or a TG of it), warnings,
//                           note }; throws if the text is not a file of
//                           kind. note: what else to say of it, or '':
//                           the TGs past the editor's that play, and
//                           those of a synth that is not here
//   f.older(tg)             a TG that the browser kept, by a page that did not have
//                           its synth yet: as this page has it
//   f.checkTG(tg, where)    { tg: a file's TG, checked, as the Pi exports
//                           it (perfjson.tg: what is not the default, the
//                           voice a table), warnings, kept, voiceKept: what
//                           is not understood of the TG and its voice (kept.js) }

import { fxNumber, fxValue } from './schema.js';
import { putBack, withKept } from './kept.js';
import { at, equal, given, isObject, isTable, leaves, plain, put } from './util.js';

export const Format = 'minidexed', FormatVersion = 1;
const Kinds = { performance: 'a performance', tg: 'a TG' };


export function perfFiles(schema, cores, { tgs = 8 } = {}) {
	const S = schema.sections, DX7 = cores.first;
	const known = new Set([...S.tg.keys(), ...S.performance.keys()]);	// (perffile's by_path)
	// perffile.lua's check (kinds.lua's): [value, kept to its range], or
	// null if it is not one
	function check(f, v, core = DX7) {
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
		default: return core.check(f, v);
		}
		return null;
	}
	// One setting of a file: its value, checked, or undefined (the default);
	// warnings as perffile.lua's get; kept: a list for what it is not
	function setting(file, f, warnings, where, kept, core) {
		const v = at(file, f.path);
		if (!given(v)) return undefined;
		const c = check(f, v, core);
		if (!c || c[1]) kept.push([[f.path, v, c ? c[0] : f.default ?? null]]);
		if (!c) { warnings.push(where + f.path); return undefined; }
		if (c[1]) warnings.push(`${where}${f.path} (kept to its range)`);
		return c[0];
	}

	// perffile.lua's unknown: the settings a TG's table has that are not
	// settings
	function unknown(file, warnings, where, kept, core) {
		const no = (path, v) => {
			warnings.push(`${where}${path} (not a setting)`);
			if (given(v)) kept.push([[path, v, null]]);
		};
		for (const [k, v] of Object.entries(file)) {
			if (isObject(v) && !core.VoiceKeys.has(k)) {
				for (const [k2, v2] of Object.entries(v))
					if (!known.has(`${k}.${k2}`) && !core.settings?.has(`${k}.${k2}`)) no(`${k}.${k2}`, v2);
			} else if (!known.has(k)) no(k, v);
		}
	}

	// A TG that plays another synth than the DX7: without the DX7's settings, which are beside the host's, and the edit
	// gives every TG; nor what is the edit's alone
	const without = tg => Object.fromEntries(Object.entries(tg).filter(([k]) => !DX7.OwnKeys.has(k) && k !== 'sounds' && !(others.has(k) && k !== tg.synth)));
	const others = new Set(cores.list.filter(c => c !== DX7).map(c => c.Name));	// (their settings of a TG that plays another now: the edit's)

	// A setting as the synth has it: the DX7's that is another's too has a default of its own there
	const fieldOf = (core, f) => core?.tone?.get(f.path) ?? f;
	const isTone = (core, path) => core?.ToneKeys?.has(path.split('.')[0]) ?? false;

	function checkTG(file, where = '') {
		const warnings = [], kept = [], voiceKept = [];
		file = isObject(file) ? file : {};
		const synth = cores.saved(file), core = cores.of({ synth });
		if (!core) {				// (kept as it is)
			const { synth: name, core: own, ...rest } = without(file);
			const { tg, warnings, kept } = checkTG(rest, where);
			if (own !== undefined) tg.core = structuredClone(own);
			for (const [k, v] of Object.entries(file)) if (DX7.OwnKeys.has(k) && given(v)) kept.push([[k, v, null]]);
			return { tg: { ...tg, synth }, warnings, kept, voiceKept };
		}
		if (core === DX7) file = Object.fromEntries(Object.entries(file).filter(([k, v]) => k !== 'synth' || v !== DX7.Name));	// (it need not be said)
		file = core.readTG(file, warnings, where, kept);
		const read = kept.length;
		const voice = core.voiceOf(file, warnings, where, voiceKept);
		const tg = {};
		for (const any of [...S.tg.values(), ...core.settings?.values() ?? []]) {
			const f = fieldOf(core, any);
			if (f.path === 'voice_data' || (core !== DX7 && f.own && !core.tone.has(f.path))) continue;
			const v = setting(file, f, warnings, where, kept, core);
			if (v !== undefined && !equal(v, f.default) && !(voice && core.VoiceKeys.has(f.path))) put(tg, f.path, v);
		}
		unknown(file, warnings, where, kept, core);
		// (what is not understood of those in the synth's own table goes back there)
		for (const [entry] of kept.slice(read)) if (isTone(core, entry[0])) entry[0] = `core.${core.Name}.${entry[0]}`;
		if (core !== DX7) tg.synth = core.Name;
		if (voice) tg.voice_data = voice;
		else if (given(file.voice_data) && file.voice_data !== '') kept.push([['voice_data', file.voice_data, core.initVoice()]]);
		return { tg, warnings, kept, voiceKept };
	}

	// A TG so read, for the edit: it plays INIT VOICE if it has none
	function tgOf({ tg, kept, voiceKept }) {
		tg = withKept(tg, kept);
		if (tg.voice_data) tg.voice_data = withKept(tg.voice_data, voiceKept);
		return tg;
	}

	// the effects: each a parameter of the engine's, read as fx.lua's apply
	// reads it (a number past its range kept to it, unsaid), as a file has
	// it; warned of as performance.lua's Sections warn
	function checkEffects(effects, warnings, kept) {
		const out = {};
		if (!isObject(effects)) return out;
		for (const [path, v] of leaves(effects, '', { lists: false })) {
			const f = S.effects.get(path);
			const n = f ? fxNumber(f, v) : null;
			if (n === null) warnings.push(`effects.${path}: not an effect parameter, or not a value of it: ignored`);
			else put(out, path, fxValue(f, n));
			const plays = f ? at(out, path) ?? f.default : null;
			if (plays !== v) kept.push([[`effects.${path}`, v, plays]]);
		}
		return out;
	}

	// (a TG whose synth this page did not have: its voice in core, as a file has it, and the DX7's settings the edit's)
	function older(tg) {
		const core = cores.of(tg);
		if (core && core !== DX7 && isObject(tg.core?.[core.Name])) {
			const { kept = [], ...rest } = without(tg), c = checkTG(rest);
			return fullTG(tgOf({ ...c, kept: [...(Array.isArray(kept) ? kept : []), ...c.kept] }));
		}
		return core === DX7 ? DX7.readTG(tg) : tg;
	}

	// ---- the edit

	function fullTG(file = {}) {
		const tg = {}, core = cores.of(file);
		for (const f of S.tg.values()) {
			if (f.path === 'voice_data') continue;
			put(tg, f.path, structuredClone(fieldOf(core, f).default));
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
	const EditKeys = ['kept', 'more_tgs'];	// (the edit's own names)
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

	// A TG of the edit as a file has it: every setting but those its voice
	// table replaces, and no empty tables
	function fileTG(tg) {
		const out = {};
		const core = cores.of(tg);
		if (core !== DX7) return otherTG(core, tg);
		for (const [k, v] of Object.entries(plain(tg ?? {}))) {
			if (k === 'sounds' || others.has(k)) continue;
			if (core.VoiceKeys.has(k) && isObject(tg.voice_data)) continue;
			if (isObject(v) && !Object.keys(v).length) continue;
			out[k] = v;
		}
		const v = tg?.voice_data;
		if (isObject(v)) out.voice_data = putBack(core.fileVoice(v), v.kept, path => at(v, path));
		// (the voice as it plays, without its own list; none: INIT VOICE)
		const voice = () => (isObject(v) ? { ...v, kept: undefined } : core.initVoice());
		return putBack(out, tg?.kept, path => (path === 'voice_data' ? voice() : played(tg, path, S.tg)));
	}
	// The same of one that another synth plays: its voice in that one's table. core null: not here, as the file had it (or
	// as this page had it, when it had the synth)
	function otherTG(core, tg) {
		const { synth, core: tables, ...rest } = without(plain(tg)), v = tg.voice_data;
		const out = { synth, ...rest };
		if (tables !== undefined) out.core = tables;
		if (core ? isObject(v) : isObject(v) && !DX7.valid(v) && !isObject(tables?.[synth])) {
			const voice = core ? putBack(core.fileVoice(v), v.kept, path => core.played(v, path)) : plain(v);
			out.core = { ...out.core, [synth]: { ...out.core?.[synth], voice_data: voice } };
		}
		for (const [path, f] of core?.tone ?? []) {
			const v = at(tg, path);
			if (v !== undefined && !equal(v, f.default)) put(out, `core.${synth}.${path}`, structuredClone(v));
		}
		const own = `core.${synth}.`;
		if (!core) return putBack(out, tg.kept);
		putBack(out, tg.kept, path => {
			const mine = path.startsWith(own) && path.slice(own.length);
			if (mine && isTone(core, mine)) return played(tg, mine, core.tone);
			return DX7.OwnKeys.has(path.split('.')[0]) || path === 'core' || path.startsWith('core.') ? at(out, path)
				: played(tg, path, S.tg) ?? core.settings.get(path)?.default;
		});
		// (its own settings: in its table too)
		const { [synth]: table, ...all } = out;
		return isObject(table) ? { ...all, core: { ...out.core, [synth]: { ...table, ...out.core?.[synth] } } } : out;
	}
	// What o plays at path, for putBack: a group with every value at its default is nothing (the edit makes it,
	// where a file may have had a value that was none)
	function played(o, path, fields) {
		const v = at(o, path);
		return isObject(v) && [...leaves(v, path)].every(([p, x]) => x === fields.get(p)?.default) ? undefined : v;
	}
	// drops the empty tables that the edit makes as it is edited: of what it edits, not of a script's data
	const Edited = new Set(['effects', ...[...S.performance.keys()].map(p => p.split('.')[0])]);
	function tidy(o, keys = Object.keys(o)) {
		for (const k of keys) {
			const x = o[k];
			if (isTable(x)) tidy(x);
			if (isObject(x) && !Object.keys(x).length && !Array.isArray(o)) delete o[k];
		}
		return o;
	}
	// (a performance: every effect's parameter, as every TG's setting, the
	// default for what the edit has not: else the Pi would play its own
	// settings' value for it)
	function text(kind, body) {
		body = plain(body ?? {});
		const { kept } = body;
		if (kind === 'performance') {
			const effects = body.effects ?? {};
			for (const f of S.effects.values()) put(effects, f.path, at(effects, f.path) ?? f.default);
			body.effects = effects;
			const fields = new Map([...S.performance, ...[...S.effects].map(([p, f]) => [`effects.${p}`, f])]);
			putBack(body, kept, path => played(body, path, fields));
		}
		const out = kind === 'tg' ? fileTG(body) : {
			...tidy({ ...body, tg: undefined, more_tgs: undefined }, Object.keys(body).filter(k => Edited.has(k))),
			tg: [...(body.tg ?? []).map(fileTG), ...(body.more_tgs ?? [])] };
		const name = kind === 'performance' ? { name: out.name } : {};	// (first: what a reader looks for)
		return JSON.stringify({ format: Format, kind, version: FormatVersion, ...name, ...out }, null, '\t') + '\n';
	}

	// ---- reading

	// (what to say of the TGs that play another synth: numbered, but for a TG file's)
	const foreign = tgs => tgs.flatMap((tg, t) => (cores.foreign(tg)
		? [`${tgs.length > 1 ? `TG ${t + 1}` : 'This TG'} plays the synth ${tg.synth}, which only the Pi has: its voice is kept as it is.`] : [])).join(' ');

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
			const c = checkTG(body);
			return { value: fullTG(tgOf(c)), warnings: c.warnings, note: foreign([c.tg]) };
		}
		const warnings = [], kept = [];
		for (const k of EditKeys) if (k in body) { warnings.push(`${k} (not a setting)`); delete body[k]; }
		const list = Array.isArray(body.tg) ? body.tg : [];
		const tg = [];
		for (let t = 0; t < tgs; t++) {
			const c = checkTG(list[t], `tg[${t + 1}].`);
			warnings.push(...c.warnings);
			if (!c.tg.voice_data) {		// (the Pi would play the bank's)
				if (isObject(list[t]) && !cores.foreign(c.tg)) warnings.push(`tg[${t + 1}].voice_data: none: INIT VOICE`);
				c.tg.voice_data = DX7.initVoice();
			}
			tg.push(tgOf(c));
		}
		const more = list.slice(tgs), ch = S.tg.get('channel');
		const heard = more.flatMap((t, i) => ((check(ch, t?.channel)?.[0] ?? ch.default) !== 'off' ? [tgs + 1 + i] : []));
		const past = heard.length ? `The editor has ${tgs} TGs: TG ${heard.join(', ')} ${heard.length > 1 ? 'are' : 'is'} not shown or played here, but kept as in the file, and exported and sent with the rest: a Pi that has so many TGs plays ${heard.length > 1 ? 'them' : 'it'}.` : '';
		const note = [foreign(tg), past].filter(Boolean).join(' ');
		const own = {};
		for (const f of S.performance.values()) {
			const v = setting(body, f, warnings, '', kept);
			if (v !== undefined) put(own, f.path, v);
		}
		for (const f of S.performance.values()) {
			const [k] = f.path.split('.');
			if (k !== f.path && given(body[k]) && !isObject(body[k])) {
				warnings.push(k);
				kept.push([[k, body[k], null]]);
			}
			for (const [path, v] of isObject(body[k]) ? leaves(body[k], k, { lists: false }) : [])
				if (!known.has(path)) kept.push([[path, v, null]]);
			delete body[k];
		}
		Object.assign(body, own);
		body.effects = checkEffects(body.effects, warnings, kept);
		return { value: editOf({ ...withKept(body, kept), tg: [...tg, ...more] }), warnings, note };
	}

	return { fullTG, editOf, text, read, checkTG, older };
}
