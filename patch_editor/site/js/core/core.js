// The synths of the editor: the DX7 (dexed/, the one with files and widgets of its own), and each that a
// description says all of (described.js; site/cores/NAME.json, made from src/cores/NAME). Which one a TG plays is
// its setting synth. Nothing keeps a core: it asks here with the TG, each time. The plan: notes/editor-cores.md.
//
//   const cores = createCores(schema, engine, descriptions)     engine: the wasm module, started;
//                             descriptions: the JSON files' (none: the DX7 alone)
//   cores.list, cores.first   the cores there are, and the DX7, which a TG plays that names none
//   cores.refused             [{ name, why }]: those described that cannot play here (another engine's)
//   cores.of(tg)              the core of a TG of the edit; null: it plays one that is not here
//   cores.foreign(tg)         the name of that one; null: the TG's is here
//   cores.saved(file)         the name of the synth that a TG of a file plays (cores.lua's of_saved)
//
// A core has:
//   Name, Label, number       the Pi's name for it, what people read, and its place in the engine
//   first                     true: the DX7's, which a TG plays that names none
//   Parts                     what the Phone layout shows one at a time: [[id, label], ...]
//   initVoice()               a voice to start from, a table
//   valid(v)                  whether v can be a voice of it at all (what the browser kept)
//   VoiceKeys                 a TG's settings that a voice in voice_data replaces
//   check(f, v)               a value of a kind of its own (schema field f): [value, whether it was
//                             changed], or null
//   readTG(file, warnings, where, kept)    a file's TG with what is this core's beside the host's settings,
//                             before it is checked; what is not, in the list kept (kept.js)
//   voiceOf(file, warnings, where, kept)   its voice as the edit has it, or null; what of it is not understood
//                             in the list kept
//   fileVoice(v)              a voice of the edit, as a file has it; played(v, path): (a described one's) what of it is at
//                             path there, for kept.js
//   settings                  (a described one's) its own settings of a TG: Map path -> field
//   tone, ToneKeys            (a described one's) its filter and compressor (tone.lua), which are the DX7's settings with
//                             defaults of its own: Map path -> field; and the names that they have in its table in a file
//   voiceSync(call, tgs)      .sync(t, voice, tg): the engine that plays kept in step; .leave(t): the TG goes to
//                             another synth
//   panel(tab)                { tab, schema }: the layout's TG tab as this synth has it, and the schema for it
//   widgets(state, { preparing, t })   its widgets for the layout's items: { name: fn (item, root, control) }; and a
//                             described one's notes on its cards (ui/cardnote.js)
//   tgLost(tg, t, mod)        (the DX7's) what a voice file leaves out of what TG t (from 0) and the performance's
//                             modulation make of the voice: texts
//   voices                    voice files, as synths of its kind have them (.syx: dexed/dx7.js); null: none
//   banks                     (a described one's) its factory voices: [{ name, voices }]
//   OwnKeys                   (the DX7's) a TG's settings that are its alone, though beside the host's in a file

import { createDexed } from './dexed/dexed.js';
import { described } from './described.js';
import { isObject } from '../util.js';

export function createCores(schema, engine, descriptions = []) {
	const numbers = new Map();
	for (let i = 0, p; (p = engine._ed_core_name(i)); i++) numbers.set(engine.UTF8ToString(p), i);
	const first = createDexed(schema, engine), list = [first], refused = [];
	first.number = numbers.get(first.Name);
	for (const d of descriptions) {
		try { list.push(described(d, { schema, engine, number: numbers.get(d.name), first })); }
		catch (e) { refused.push({ name: d?.name, why: e.message }); }
	}
	const by = new Map(list.map(c => [c.Name, c]));
	const name = tg => (typeof tg?.synth === 'string' ? tg.synth : first.Name);
	// One that names none is the DX7's, unless all that it has of a synth is another's (a kernel with one
	// core writes no synth)
	function saved(file) {
		if (typeof file?.synth === 'string') return file.synth;
		const others = isObject(file?.core) ? Object.keys(file.core) : [];
		return others.length === 1 && !Object.keys(file).some(k => first.OwnKeys.has(k)) ? others[0] : first.Name;
	}
	return { list, first, refused, saved,
		of: tg => by.get(name(tg)) ?? null,
		foreign: tg => (by.has(name(tg)) ? null : name(tg)) };
}
