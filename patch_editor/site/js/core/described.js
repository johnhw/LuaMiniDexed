// A synth core for the editor, made of its description alone (site/cores/NAME.json, from src/cores/NAME/lua/NAME.lua
// by tools/export-editor-schema.lua): what the Pi does with it in corespec.lua and synthcore.lua, written again. The
// golden vectors (tests/vectors/cores/) check that the two give the same. No synth and no parameter is known here.
//
// A voice in the edit is a table: its name, and every parameter's value, nested as in a file
// ({ name: 'Lead', osc1: { width: 50 } }). What a core has: core.js.
//
//   described(d, { schema, engine, number, first })   throws if the engine's parameters are not the description's
//   parametersOf(d)       its parameters: [{ path, row, default }], the groups spread out
//   core.names            its parameters as the engine numbers them; core.values(voice): a voice's, in that order

import { at, given, isObject, isTable, put } from '../util.js';
import { fieldOf, tgTab, voiceTab } from '../ui/panel.js';

const TG = 'tg{tg}.voice.';			// (how the name of each of a voice's groups begins)
const PerBank = 128;				// (corespec.lua's MostVoices)

export function parametersOf(d) {
	return d.groups.flatMap(g => Array.from({ length: g.count ?? 1 }, (_, i) => g.rows.map(row => ({
		path: g.prefix.slice(TG.length).replace('{n}', i + 1) + row.path, row,
		default: Array.isArray(row.default) ? row.default[i] : row.default }))).flat());
}

// corespec.lua's fits: v if it is a value of the row; else the nearest one, if it is only past the range; undefined
function fit(row, v) {
	switch (row.kind) {
	case 'number': case 'real':
		if (typeof v !== 'number' || !Number.isFinite(v) || (row.kind === 'number' && !Number.isInteger(v))) return undefined;
		return Math.max(row.min, Math.min(row.max, v));
	case 'bool': return typeof v === 'boolean' ? v : undefined;
	case 'choice': return row.choices.includes(v) ? v : undefined;
	}
	return undefined;
}
// corespec.lua's to_engine
const number = (row, v) => (row.kind === 'bool' ? +v : row.kind === 'choice' ? Math.max(0, row.choices.indexOf(v)) : v);

export function described(d, { schema, engine: M, number: place, first }) {
	const params = parametersOf(d), byPath = new Map(params.map(p => [p.path, p]));
	const odd = params.find(p => !['number', 'real', 'bool', 'choice'].includes(p.row.kind));
	if (odd) throw new Error(`${odd.path}: the editor has no ${odd.row.kind} yet`);
	if (place === undefined) throw new Error('this engine has no such synth');
	const theirs = [];
	for (let i = 0, p; (p = M._ed_core_param_name(place, i)); i++) theirs.push(M.UTF8ToString(p));
	const mine = params.map(p => p.path);
	if ([...theirs].sort().join() !== [...mine].sort().join()) throw new Error('its description is not that of this engine');
	const order = theirs.map(path => byPath.get(path));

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
				if (isObject(v) && Object.keys(v).length && mine.some(p => p.startsWith(`${path}.`))) { walk(v, `${path}.`); continue; }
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
		const { voices } = banks[one('bank', banks.length) - 1], n = one('voice', PerBank);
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
			for (const [k, v] of Object.entries(t)) {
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

	const values = voice => order.map(p => number(p.row, at(voice, p.path) ?? p.default));

	// What the engine has of each TG's voice: what differs is sent, one by one if it is little (a drag), while notes play
	const LoadOver = 8;
	function voiceSync(call, tgs) {
		const sent = Array.from({ length: tgs }, () => null);
		return {
			sync(t, voice) {
				const now = values(voice), was = sent[t];
				const changed = was ? now.flatMap((v, i) => (v === was[i] ? [] : [i])) : [];
				if (!was || changed.length > LoadOver) call('ed_voice_params', t, Float32Array.from(now), now.length);
				else for (const i of changed) call('ed_voice_param', t, i, now[i]);
				sent[t] = now;
			},
			leave(t) { sent[t] = null; },
		};
	}

	const fields = new Map([['name', { path: 'name', label: 'Name', type: 'text', size: d.name_size, default: '' }],
		...params.map(p => [p.path, fieldOf(p.row, p.path, p.default)])]);
	const tg = new Map([...schema.sections.tg].filter(([path, f]) => !f.own && !d.omit.includes(path)));

	return {
		Name: d.name, Label: d.label, number: place, Parts: ['voice', 'tg'], VoiceKeys, banks, voices: null, values, names: theirs,
		initVoice: () => structuredClone(banks[0].voices[0]),
		valid: v => isObject(v) && typeof v.name === 'string' && !first.valid(v),
		check: () => null, readTG, voiceOf, fileVoice, voiceSync, readVoice,
		panel: tab => {
			const settings = tgTab(tab, tg, d.labels);
			const voice = voiceTab(d);
			return { tab: { ...settings, groups: [...voice, ...settings.groups], cards: { voice: voice.length, tg: settings.groups.length } },
				schema: { ...schema, sections: { ...schema.sections, voice: fields, tg } } };
		},
		widgets: () => ({}),
	};
}
