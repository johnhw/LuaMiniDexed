// The voice of each TG as the engine plays it, kept in step with the edit (sound.js):
// patch.lua's from_table (dx7.js) and its operators' extension (op_ext_from_table), a
// table wave's table, a morph's 2 to 8 (waves.lua: waves.js). A change of a few bytes is
// written while notes play (as a SysEx parameter change), more loads the voice.
//
//   const v = voiceSync({ schema, DX7, engine, call, tgs })     as createSound's
//   v.sync(t, voice)     TG t's voice, a voice table
//   v.leave(t)           it goes to another synth: its tables are free, and its voice is loaded when it is back

import { tableSlots, MaxHarmonics, MostTables } from './waves.js';
import { NameOffset, NameSize, OpsOn } from './dx7.js';

const LoadOver = 8;			// more bytes changed than this: the voice is loaded

export function voiceSync({ schema, DX7, engine: M, call, tgs }) {
	const ExtSize = schema.ext.size;
	if (M._ed_ext_size() !== ExtSize || M._ed_max_harmonics() < MaxHarmonics || M._ed_op_tables_most?.() !== MostTables)
		throw new Error('the engine is not the one dx7.js and waves.js were written for (its extension size, its harmonics, morph waves)');

	// (the operator being assigned: the engine refuses to rewrite a slot it plays)
	let assigning = null;
	const play = (t, op, list) => call('ed_op_tables', t, op, Uint8Array.from(list), list.length);
	const slots = tableSlots(M._ed_table_slots(), (slot, amps, mine, phases) => {
		const n = amps.length;
		if (mine && assigning) play(...assigning, []);
		call('ed_wave_table', slot, Float32Array.from(amps), phases ? Float32Array.from(phases) : new Float32Array(n), n);
	});

	// what the engine was last sent, each TG's
	const sent = Array.from({ length: tgs }, () => ({
		voice: null, ext: Array.from({ length: 6 }, () => new Uint8Array(ExtSize)), mask: 63 }));

	function sync(t, voice) {
		const s = sent[t];
		let built;
		try { built = DX7.fromTable(voice).bytes; } catch { return; }	// (not a voice: as it was)
		const changed = [];
		for (let i = 0; i < OpsOn; i++) if (!s.voice || s.voice[i] !== built[i]) changed.push(i);
		const outsideName = changed.filter(i => i < NameOffset || i >= NameOffset + NameSize).length;	// (the name: no reload for it)
		if (!s.voice || outsideName > LoadOver) {
			call('ed_load_voice', t, built);		// (every operator on, no extension)
			s.ext.forEach(e => e.fill(0));
			for (let op = 0; op < 6; op++) { slots.release(t, op); play(t, op, []); }
			s.mask = 63;
		} else {
			for (const i of changed) call('ed_write_voice', t, i, built[i]);
		}
		s.voice = built;
		// the operators' extension
		for (let op = 0; op < 6; op++) {
			const x = DX7.extBytes(voice.ops?.[op], op === 0 ? voice : null);
			if (x.bytes.every((v, i) => v === s.ext[op][i])) continue;
			call('ed_op_ext', t, op, x.bytes);
			assigning = [t, op];
			const list = slots.assign(t, op, x.wave, x.p1, x.p2);
			assigning = null;
			play(t, op, list);
			s.ext[op] = x.bytes;
		}
		const mask = built[OpsOn] & 63;
		if (mask !== s.mask) { call('ed_op_mask', t, mask); s.mask = mask; }
	}

	function leave(t) {
		sent[t].voice = null;
		for (let op = 0; op < 6; op++) { slots.release(t, op); play(t, op, []); }
	}

	return { sync, leave };
}
