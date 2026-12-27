// The synth core dexed (src/cores/dexed), for the editor: the DX7's voices. The rest of
// the editor knows a voice as a table the schema describes (its fields: schema.json), and
// uses only what this module has; the other files of this folder are its own. What
// another core's would have: notes/patch_editor.md, For another synth.
//
//   const core = createCore(schema, engine)      engine: the wasm module, started
//   core.initVoice()          a voice to start from, a table
//   core.VoiceKeys            a TG's settings that a voice in voice_data replaces
//   core.Name, core.OwnKeys   the Pi's name for this synth, and a TG's settings that are this
//                             synth's alone (the schema's own): a TG with another in synth has none of them
//   core.foreign(tg)          the other synth that a TG plays, by name (the Pi's alone); null: this one
//   core.check(f, v)          a value of a kind of its own (schema field f): [value,
//                             whether it was changed], or null
//   core.readTG(file)         a file's TG, before it is checked (an older form)
//   core.voiceOf(file, warnings, where, kept)   its voice as the Pi keeps it, or null; what of it
//                             is not understood put in the list kept (kept.js)
//   core.fileVoice(v)         a voice of the edit, as a file has it
//   core.voiceSync(call, tgs) .sync(t, voice): the engine that plays kept in step (voice.js)
//   core.voices               voice files, as synths of its kind have them (.syx: dx7.js):
//                             read, lost, toSysex, toBank, fromTable, toTable
//   core.widgets(state)       its widgets for layout.json's items: { name: fn (item, root, control) }
//   envelope, sliderSpecs     the drawing of an envelope item (ui/render.js)

import { dx7 } from './dx7.js';
import { voiceSync } from './voice.js';
import { algorithmWidget } from './algorithm.js';
import { useEngine } from './egmodel.js';
import { isObject, isTable, given, plain } from '../util.js';
export { envelope, sliderSpecs } from './envelope.js';

const Name = 'dexed';
const VoiceKeys = new Set(['bank', 'voice', 'voice_data', 'ops', 'ops_on']);

export function createCore(schema, engine) {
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

	return {
		initVoice: () => DX7.toTable(DX7.initVoice),
		Name, foreign: tg => (typeof tg?.synth === 'string' && tg.synth !== Name ? tg.synth : null),
		OwnKeys, VoiceKeys, check, readTG, voiceOf, fileVoice,
		voiceSync: (call, tgs) => voiceSync({ schema, DX7, engine, call, tgs }),
		voices: DX7,
		widgets: state => ({ algorithm: (item, root, control) => algorithmWidget(engine, control, state, root) }),
	};
}
