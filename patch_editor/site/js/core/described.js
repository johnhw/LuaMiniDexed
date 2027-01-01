// A synth core for the editor, made of its description alone (site/cores/NAME.json, from src/cores/NAME/lua/NAME.lua
// by tools/export-editor-schema.lua): what the Pi does with it in corespec.lua and synthcore.lua, written again. The
// golden vectors (tests/vectors/cores/) check that the two give the same. No synth and no parameter is known here.
//
// A voice in the edit is a table: its name, and every parameter's value, nested as in a file
// ({ name: 'Lead', osc1: { width: 50 } }). What a core has: core.js.
//
// What a description cannot say (what a text names, and how it is got ready) is in a module of the core's own, d.module
// (src/cores/NAME/editor/code.js, copied to site/cores/NAME.js), as on the Pi it is in the description's code.
//
//   described(d, { schema, engine, number, first })   throws if the engine's parameters are not the description's
//   parametersOf(d)       its parameters: [{ path, row, default, group }], the groups spread out
//   core.names            its parameters as the engine numbers them, its own settings of a TG among them;
//                         core.values(voice, tg): a voice's, and the TG's, in that order
//   core.settings         those settings, in a TG of the edit under the synth's name (tg.sid.chip): Map "sid.chip" -> field
//   core.takes(file)      a file of the person's, by its name: the parameter that names such a one, { path, value, to }, or null
//   core.wants(voice)     what of the voice is to be got ready first (prepare.js's wants), and core.missing(path, v): why what
//                         a text names cannot be had here (undefined: it can)

import { cardNotes } from '../ui/cardnote.js';
import { at, given, isObject, isTable, put } from '../util.js';
import { drawing } from '../ui/curve.js';
import { Formats } from '../ui/formats.js';
import { pathIn, tgTab, voiceTab } from '../ui/panel.js';
import { fieldOf, spread, targetsOf } from '../ui/rows.js';

const PerBank = 128;				// (corespec.lua's MostVoices)

export const parametersOf = d => spread(d.groups).flatMap(group => group.rows.map(row => ({ path: pathIn(row), row, default: row.default, group })));

// corespec.lua's fits: v if it is a value of the row; else the nearest one, if it is only past the range; undefined
function fit(row, v) {
	switch (row.kind) {
	case 'number': case 'real':
		if (typeof v !== 'number' || !Number.isFinite(v) || (row.kind === 'number' && !Number.isInteger(v))) return undefined;
		return Math.max(row.min, Math.min(row.max, v));
	case 'bool': return typeof v === 'boolean' ? v : undefined;
	case 'choice': return row.choices.includes(v) ? v : undefined;
	case 'string': return typeof v === 'string' && new TextEncoder().encode(v).length <= row.size ? v : undefined;
	}
	return undefined;
}
// corespec.lua's to_engine; places: the engine's number of each parameter, by path (a route's target is one, from 1). A
// text's number comes once what it names is ready
const number = (row, v, places) => (row.kind === 'bool' ? +v : row.target ? (places.get(v) ?? -1) + 1
	: row.kind === 'choice' ? Math.max(0, row.choices.indexOf(v)) : row.kind === 'string' ? 0 : v);

export function described(d, { schema, engine: M, number: place, first }) {
	const params = parametersOf(d), byPath = new Map(params.map(p => [p.path, p]));
	const { lists = {}, looks = {}, drawings = {} } = d.module ?? {};
	const settings = d.settings.map(row => ({ path: row.path, row, default: row.default, setting: `${d.name}.${row.path}` }));
	const tone = new Map(Object.entries(d.tone ?? {}).map(([path, def]) => [path, { ...schema.sections.tg.get(path), default: def }]));
	const ToneKeys = new Set([...tone.keys()].map(path => path.split('.')[0]));
	for (const { path, row } of [...params, ...settings]) {
		if (!['number', 'real', 'bool', 'choice', 'string'].includes(row.kind)) throw new Error(`${path}: the editor has no ${row.kind} yet`);
		if (row.list && !lists[row.list]) throw new Error(`${path}: its editor/code.js has no list ${row.list}`);
	}
	if (!d.banks.length) throw new Error('the editor has no voices of it: its banks are not in its description');
	if (place === undefined) throw new Error('this engine has no such synth');
	const theirs = [];
	for (let i = 0, p; (p = M._ed_core_param_name(place, i)); i++) theirs.push(M.UTF8ToString(p));
	const mine = [...params.filter(p => !p.row.made), ...settings].map(p => p.path);		// (made: the engine has only what is made of them)
	if ([...theirs].sort().join() !== [...mine].sort().join()) throw new Error('its description is not that of this engine');
	const order = theirs.map(path => byPath.get(path) ?? settings.find(s => s.path === path)), places = new Map(theirs.map((path, i) => [path, i]));

	// A voice of a file's table, as the edit has it (corespec.read_voice)
	function readVoice(t, warn = () => {}, kept = []) {
		const voice = { name: given(t.name) ? String(t.name) : '' };
		for (const { path, row, default: def } of params) {
			const v = at(t, path);
			const got = given(v) ? fit(row, v) : def;
			if (got !== undefined && (got === v || !given(v))) { put(voice, path, got); continue; }
			warn(`${path}${got === undefined ? ' (not a value of it)' : ' (past its range)'}`);
			put(voice, path, got ?? def);
			kept.push([[path, v, got ?? def]]);
		}
		// what is none of its parameters: said one by one, kept by the table
		const say = (v, path) => {
			if (isTable(v) && Object.keys(v).length)
				for (const [k, x] of Object.entries(v)) say(x, `${path}.${Array.isArray(v) ? +k + 1 : k}`);
			else if (given(v)) warn(`${path} (not a voice's)`);
		};
		const walk = (o, prefix) => {
			for (const [k, v] of Object.entries(o)) {
				const path = prefix + k;
				if (byPath.has(path) || !given(v) || (!prefix && (k === 'name' || k === 'core'))) continue;
				if (isObject(v) && Object.keys(v).length && params.some(p => p.path.startsWith(`${path}.`))) { walk(v, `${path}.`); continue; }
				say(v, path);
				kept.push([[path, v, null]]);
			}
		};
		walk(t, '');
		return voice;
	}

	const banks = d.banks.map(b => ({ name: b.name, voices: b.voices.map(v => readVoice(v)) }));

	// The voice of a TG that a file names by its bank and number (synthcore.lua's: the nearest before, if it has none)
	function bankVoice(file, warnings, where) {
		const one = (key, most) => {
			const v = file[key];
			if (!given(v)) return 1;
			const got = fit({ kind: 'number', min: 1, max: most }, v);
			if (got !== v) warnings.push(`${where}${key}${got === undefined ? '' : ' (kept to its range)'}`);
			return got ?? 1;
		};
		const bank = one('bank', d.max_bank), n = one('voice', PerBank);
		if (!banks[bank - 1]) warnings.push(`${where}bank: ${bank} is on the Pi's card, not here: ${banks[0].name} plays; the bank is kept while the voice is not changed`);
		const { voices } = banks[bank - 1] ?? banks[0];
		return structuredClone(voices[Math.min(n, voices.length) - 1]);
	}

	// synthcore.lua's read_tg: its own table spread out; the other synths' tables, and the DX7's settings, kept
	function readTG(file, warnings, where, kept) {
		const out = {};
		for (const [k, v] of Object.entries(file)) {
			if (k === 'synth' || k === 'core' || !given(v)) continue;
			if (first.OwnKeys.has(k)) kept.push([[k, v, null]]);
			else out[k] = v;
		}
		if (given(file.core) && !isObject(file.core)) out.core = file.core;	// (said, and kept)
		for (const [name, t] of Object.entries(isObject(file.core) ? file.core : {})) {
			if (name !== d.name || !isObject(t)) { kept.push([[`core.${name}`, t, null]]); continue; }
			// (a bank of the card's: named again, with the voice left out, while what plays in its place is as it was)
			if (Number.isInteger(t.bank) && t.bank > banks.length && t.bank <= d.max_bank && (!given(t.voice_data) || blank(t.voice_data)))
				kept.push([[`core.${name}.voice_data`, {}, fileVoice(bankVoice(t, [], ''))], ...['bank', 'voice'].map(k => [`core.${name}.${k}`, t[k], null])]);
			for (const [k, v] of Object.entries(t)) {
				if (settings.some(s => s.path === k)) { out[name] = { ...(isObject(out[name]) ? out[name] : {}), [k]: v }; continue; }
				if (ToneKeys.has(k)) { out[k] = v; continue; }
				if (VoiceKeys.has(k)) {
					out[k] = v;
					// (what is no voice at all, while the bank's plays in its place)
					if (k === 'voice_data' && given(v) && !usable(v)) kept.push([[`core.${name}.${k}`, v, fileVoice(bankVoice(t, [], ''))]]);
					continue;
				}
				warnings.push(`${where}core.${name}.${k} (not a setting)`);
				kept.push([[`core.${name}.${k}`, v, null]]);
			}
		}
		return out;
	}
	const VoiceKeys = new Set(['bank', 'voice', 'voice_data']);

	// (an empty table: the bank's voice, as with none)
	const blank = v => isTable(v) && !Object.keys(v).length;
	const usable = v => isTable(v) && !blank(v) && (!given(v.core) || v.core === d.name);

	function voiceOf(file, warnings, where, kept = []) {
		const v = file.voice_data;
		if (usable(v))
			return readVoice(v, text => warnings.push(`${where}voice_data.${text}`), kept);
		if (given(v) && !blank(v)) warnings.push(`${where}voice_data`);
		return bankVoice(file, warnings, where);
	}

	// (corespec.write_voice: what is not at its default)
	function fileVoice(v) {
		const out = { name: v.name ?? '' };
		for (const p of params) {
			const x = at(v, p.path) ?? p.default;
			if (x !== p.default) put(out, p.path, x);
		}
		return out;
	}

	// What a file's voice would have at path, for what is kept of it (kept.js): a group with all at its default is nothing
	function played(v, path) {
		const x = at(v, path), group = params.filter(p => p.path.startsWith(`${path}.`));
		return group.length && group.every(p => valueOf(v, p) === p.default) ? undefined : x;
	}
	const valueOf = (voice, p) => at(voice, p.path) ?? p.default;
	const values = (voice, tg) => order.map(p => number(p.row, p.setting ? at(tg, p.setting) ?? p.default : valueOf(voice, p), places));

	// ---- what a text names (synthcore.lua's plain_store, prepare.lua)

	const listed = order.flatMap((p, i) => (p.row.list ? [{ ...p, at: i, list: lists[p.row.list] }] : []));
	const missing = (path, v) => {
		const { list } = listed.find(p => p.path === path) ?? {};
		return list && !list.names().includes(v) ? `It is on the Pi's card, not here: ${list.without}. The voice keeps the name.` : undefined;
	};
	// A file of the person's, by its name: the parameter of a voice that names such a one: { path, value, to (where on the
	// card it belongs) }, or null
	const takes = file => listed.flatMap(p => { const got = p.list.dropped?.(file); return got ? [{ path: p.path, ...got }] : []; })[0] ?? null;
	function wants(voice, t = 0) {		// (t: which TG's, from 0)
		return listed.flatMap(p => {
			const v = valueOf(voice, p), { list } = p, of = p.path.slice(0, p.path.length - p.row.path.length);
			if (!list.open || !(list.file || list.names().includes(v))) return [];
			const key = list.file ? list.file : list.key ? list.key(v, name => valueOf(voice, byPath.get(of + name)), t + 1) : v;
			if (key === '') return [];
			const place = (name, x) => byPath.get(of + name).row.choices.indexOf(x);
			return [{ at: p.at, key: `${p.row.list}\n${key}`, open: list.open(key, place), step: list.step, close: list.close, error: list.error, keep: list.keep, file: list.file }];
		});
	}

	// What the engine has of each TG's voice: what differs is sent, one by one if it is little (a drag), while notes play
	const LoadOver = 8;
	function voiceSync(call, tgs) {
		const sent = Array.from({ length: tgs }, () => null);
		return {
			sync(t, voice, tg) {
				const now = values(voice, tg), was = sent[t], need = wants(voice, t);
				const changed = was ? now.flatMap((v, i) => (v === was.now[i] ? [] : [i])) : [];
				const keys = need.map(w => w.key).join('\0');
				if (!was || keys !== was.keys || changed.length > LoadOver) call('prepare', t, Float32Array.from(now), need);
				else for (const i of changed) call('ed_voice_param', t, i, now[i]);
				sent[t] = { now, keys };
			},
			leave(t) { sent[t] = null; },
		};
	}

	const targets = targetsOf(params);
	const fields = new Map([['name', { path: 'name', label: 'Name', type: 'text', size: d.name_size, default: '' }],
		...params.map(p => {
			const f = fieldOf(p.row, p.path, p.default), look = looks[p.path] && (v => looks[p.path](v, { note: Formats.note }));
			if (p.row.target) f.names = p.row.choices.map(c => targets.get(c)?.label ?? c);
			if (!p.row.list) return [p.path, look ? { ...f, format: look } : f];
			return [p.path, { ...f, type: 'list', choices: lists[p.row.list].names(), shown: look ?? String }];
		})]);
	const own = new Map(settings.map(s => [s.setting, fieldOf(s.row, s.setting, s.default)]));
	const tg = new Map([...[...schema.sections.tg].filter(([path, f]) => tone.has(path) || (!f.own && !d.omit.includes(path)))
		.map(([path, f]) => [path, tone.get(path) ?? f]), ...own]);

	const voice = voiceTab(d);
	const core = {
		Name: d.name, Label: d.label, number: place, Parts: [...voice.parts, ['tg', 'TG']], VoiceKeys, banks, voices: null, values, names: theirs, wants, missing, takes, settings: own, targets, routes: voice.routes,
		initVoice: () => structuredClone(banks[0].voices[0]),
		valid: v => isObject(v) && typeof v.name === 'string' && !first.valid(v),
		tone, ToneKeys, check: () => null, readTG, voiceOf, fileVoice, played, voiceSync, readVoice,
		panel: tab => {
			const settings = tgTab(tab, tg, d.labels);
			return { tab: { ...settings, groups: [...voice.groups, ...settings.groups], cards: { voice: voice.groups.filter(g => g.area === 'voice').length, tg: settings.groups.length } },
				schema: { ...schema, sections: { ...schema.sections, voice: fields, tg }, targets } };
		},
		widgets: (state, page) => ({ ...cardNotes({ core, state, ...page }),
			drawing: ({ name }, root) => {
				const { reads, curve } = drawings[name], of = path => (byPath.has(path) ? [`${root}.${path}`, byPath.get(path)]
					: [`tg.${page.t}.${d.name}.${path}`, settings.find(s => s.path === path)]);
				return drawing({ paths: reads.map(p => of(p)[0]), curve: () => curve(path => { const [p, row] = of(path); return state.get(p) ?? row.default; },
					(native, ...a) => M[`_${native}`](...a)) }, state);
			} }),
	};
	return core;
}
