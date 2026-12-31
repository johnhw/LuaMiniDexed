// The synth core dexed (src/cores/dexed), for the editor: the DX7's voices, which have files,
// widgets and a sound of a form of their own. The other files of this folder are its own; the rest
// of the editor reaches it through core.js, which says what a core has.

import { dx7 } from './dx7.js';
import { voiceSync } from './voice.js';
import { algorithmWidget } from './algorithm.js';
import { useEngine } from '../../ui/egmodel.js';
import { envelope, sliderSpecs } from '../../ui/rateslevels.js';
import { at, isObject, isTable, given, plain } from '../../util.js';

const Name = 'dexed';
const VoiceKeys = new Set(['bank', 'voice', 'voice_data', 'ops', 'ops_on']);
const Parts = [['voice', 'Voice'], ...[1, 2, 3, 4, 5, 6].map(n => [`op${n}`, `OP${n}`]), ['tg', 'TG']];

export function createDexed(schema, engine) {
	const S = schema.sections;
	const OwnKeys = new Set([...VoiceKeys, ...[...S.tg.values()].filter(f => f.own).map(f => f.path.split('.')[0])]);
	useEngine(engine);			// (the envelopes drawn: egmodel.js)
	const scratch = engine._malloc(16);
	const DX7 = dx7(schema, { tx81zFreq: ext => { engine.HEAPU8.set(ext, scratch); return engine._ed_tx81z_freq(scratch); } });

	const waveNames = new Set([...schema.waves.values()].flatMap(w => w.params.map(p => p.path)));
	// the extension's keys (tx81z.mode: tx81z), an operator's and the
	// voice's own, and the waves' parameters
	const ExtKeys = new Set([...Object.keys(schema.ext.at).map(k => k.split('.')[0]), ...waveNames]);
	const noExt = o => Object.fromEntries(Object.entries(o).filter(([k]) => !ExtKeys.has(k)));

	function check(f, v) {
		if (f.type !== 'ops') return null;
		if (!isObject(v) && !Array.isArray(v)) return null;
		if (Array.isArray(v) ? v.length > 6 : !Object.keys(v).every(k => /^[1-6]$/.test(k))) return null;
		try { DX7.normalize({ ops: opsList(v) }); } catch { return null; }
		return [v, false];
	}
	// a TG's ops ({ "3": { wave: "W5" } }, as patch.ops_from_ext has it; or
	// a list, from OP1) as a voice table's list of six
	const opsList = ops => Array.from({ length: 6 }, (_, i) => (Array.isArray(ops) ? ops[i] : ops[i + 1]) ?? null);

	const readTG = file => (typeof file.compressor === 'boolean'	// an older file's: on or off
		? { ...file, compressor: { enabled: file.compressor } } : file);

	// A file's voice_data as the Pi keeps it (a voice table), or null
	function voiceOf(file, warnings, where, kept = []) {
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
			const voice = DX7.normalize(t, warn);
			keep(t, voice, kept);
			return voice;
		} catch (e) {
			warn(e.message);
			return null;
		}
	}

	// What of a file's voice t is not in voice, which plays: names that are none of its fields; and a wave that is
	// not here, with all its operator has that no other wave would, as one thing
	function keep(t, voice, kept) {
		const names = (o, fields, prefix) => {
			const list = [], all = [...fields.keys(), ...waveNames, ...Object.keys(schema.ext.at)], known = new Set(all);
			const walk = (table, at) => {
				for (const [k, v] of Object.entries(table)) {
					const path = at + k;
					if (known.has(path) || !given(v)) continue;
					if (isTable(v) && all.some(f => f.startsWith(path + '.'))) walk(v, path + '.');
					else list.push([prefix + path, v, null]);
				}
			};
			walk(o, '');
			return list;
		};
		const { ops, ...rest } = t;
		kept.push(...names(rest, S.voice, '').map(x => [x]));
		(Array.isArray(ops) ? ops : []).slice(0, 6).forEach((o, i) => {
			if (!isObject(o)) return;
			const at = `ops.${i}.`, unknown = names(o, S.op, at);
			if (typeof o.wave !== 'string' || schema.waves.has(o.wave)) kept.push(...unknown.map(x => [x]));
			else kept.push([[`${at}wave`, o.wave, voice.ops[i].wave ?? null], ...unknown,
				...[...waveNames].filter(k => given(o[k])).map(k => [at + k, o[k], voice.ops[i][k] ?? null])]);
		});
	}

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

	// What a DX7 file of the voice of TG t (from 0) leaves out of how it sounds there: what the TG adds to its voice,
	// and the performance's modulation (mod). The compressor is on unless it is turned off: not worth a word.
	// What is about the mix (volume, pan, sends) and about playing (channel, keys, controllers) is no part of a voice
	function tgLost(tg, t, mod) {
		const v = path => at(tg, path) ?? S.tg.get(path).default;
		const set = (...paths) => paths.some(p => v(p) !== S.tg.get(p).default);
		const signed = path => (v(path) > 0 ? '+' : '') + v(path);
		const moves = r => {
			if (!isObject(r) || typeof r.target !== 'string' || r.depth === 0) return false;
			const [first] = r.target.split('.'), n = /^tg(\d+)$/.exec(first)?.[1] ?? r.tg;
			return given(n) ? +n === t + 1 : first !== 'master_volume' && ![...S.effects.keys()].some(p => p.startsWith(`${first}.`));
		};
		return [
			set('filter.mode', 'cutoff', 'resonance') && `the TG's filter (${v('filter.mode')}, cutoff ${v('cutoff')}, resonance ${v('resonance')})`,
			set('overdrive') && `the TG's overdrive (${v('overdrive')} dB)`,
			set('detune') && `the TG's detune (${signed('detune')} cents)`,
			set('note_shift') && `the TG's note shift (${signed('note_shift')} semitones)`,
			set('tuning') && `the TG's scale (${v('tuning')})`,
			Object.values(isTable(mod?.routes) ? mod.routes : {}).some(moves) && 'what the performance\'s modulation moves (LFOs, envelopes, controllers)',
		].filter(Boolean);
	}

	return {
		tgLost,
		initVoice: () => DX7.toTable(DX7.initVoice),
		first: true, Name, Label: 'DX7', Parts, OwnKeys, VoiceKeys, check, readTG, voiceOf, fileVoice,
		valid: v => isObject(v) && typeof v.name === 'string' && Array.isArray(v.ops),
		voiceSync: (call, tgs) => voiceSync({ schema, DX7, engine, call, tgs }),
		voices: DX7,
		panel: tab => ({ tab, schema }),
		widgets: state => ({
			algorithm: (item, root, control) => algorithmWidget(engine, control, state, root),
			envelope: ({ envelope: kind, path, label, range }, root) => {	// (the pitch's: the voice's; an operator's)
				const fields = kind === 'pitch' ? S.voice : S.op;
				const [rates, levels] = sliderSpecs(p => fields.get(p), path ? `${path}.` : '', kind === 'pitch' ? ' (50: no change)' : '');
				return envelope({ kind, label, rates, levels, range: range && { path: `${root}.${range}`, default: fields.get(range).default } }, state, path ? `${root}.${path}` : root);
			},
		}),
	};
}
