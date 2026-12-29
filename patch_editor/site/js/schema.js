// The schema (schema.json, made from the Pi's Lua by
// tools/export-editor-schema.lua), completed from the engine: a voice
// byte's range is the engine's (ed_voice_byte_max), so a field with byte
// gets min = shift and max = the byte's largest + shift.
//
// The effects are the engine's too (effects.cpp's tables, as fx.lua reads
// them on the Pi): a section, effects, of fields at the effect's section
// and the parameter's name ("reverb.size", "reverb.dattorro.predelay"),
// valued as a performance file has them (a switch true or false, a choice
// its name). Each also has e and p, the engine's numbers for it, and min
// and max (a choice's: 0 and the last's index). The engine must be started
// (ed_init) for these.
//
//   const schema = completeSchema(raw, engine)     raw: schema.json, parsed; engine: the wasm module
//   schema.sections.op.get('rates.0')             a field, by its path
//   schema.sections.effects.get('delay.level')    an effect's parameter
//   schema.waves.get('W5')                        a wave and its params
//   schema.responses.get('soft')                  a named response: points, interp
//   schema.initVoice                              INIT VOICE, 156 bytes (its operators on)
//   schema.ext                                    an operator's extension: size, at[name]
//   schema.sysex                                  the Pi's upload protocol (topi.js)
//   fxNumber(f, v)     an effect's value v as its number (fx.lua's
//                      to_number: a switch true, false, "on", "off" or a
//                      number; a choice its name, any case, or its index,
//                      rounded; a number kept to its range), or null: not
//                      one
//   fxValue(f, n)      a number as a file has it (fx.lua's to_file)

import { clamp } from './util.js';

export function completeSchema(raw, engine) {
	const sections = {};
	for (const name of ['voice', 'op', 'tg', 'performance']) {
		const map = new Map();
		for (const f of raw[name] ?? []) {
			if (f.byte !== undefined && f.type === 'number') {
				f.min = f.shift;
				f.max = engine._ed_voice_byte_max(f.byte) + f.shift;
			}
			map.set(f.path, f);
		}
		sections[name] = map;
	}
	sections.effects = new Map(effectFields(engine).map(f => [f.path, f]));
	return {
		sections,
		waves: new Map(raw.waves.map(w => [w.name, w])),
		responses: new Map((raw.responses ?? []).map(r => [r.name, r])),
		initVoice: Uint8Array.from(raw.init_voice.match(/../g), h => parseInt(h, 16)),
		ext: raw.ext, sysex: raw.sysex,
	};
}

const FlagLog = 2, FlagWhole = 4;	// (audio/effect_param.h: steps multiply; whole steps only)
// floats from C++, as its tables wrote them (0.95f is 0.949999988)
const tidy = x => +x.toPrecision(7);

function effectFields(M) {
	const str = p => (p ? M.UTF8ToString(p) : null);
	const fields = [];
	for (let e = 0; e < M._ed_fx_count(); e++) {
		const section = str(M._ed_fx_section(e));
		for (let p = 0; p < M._ed_fx_param_count(e); p++) {
			const name = str(M._ed_fx_param_name(e, p));
			const choices = str(M._ed_fx_param_choices(e, p));
			const def = tidy(M._ed_fx_param_default(e, p));
			const f = { path: `${section}.${name}`, e, p,
				label: name[0].toUpperCase() + name.slice(1).replace(/_/g, ' '),
				min: tidy(M._ed_fx_param_min(e, p)), max: tidy(M._ed_fx_param_max(e, p)) };
			if (choices === 'off,on') Object.assign(f, { type: 'bool', default: def !== 0 });
			else if (choices) {
				const names = choices.split(',');
				Object.assign(f, { type: 'choice', choices: names, default: names[def] });
			} else {
				Object.assign(f, { type: 'number', default: def, step: tidy(M._ed_fx_param_step(e, p)) });
				const unit = str(M._ed_fx_param_unit(e, p));
				if (unit) f.unit = unit;
				if (M._ed_fx_param_flags(e, p) & FlagLog) f.log = true;
				if (M._ed_fx_param_flags(e, p) & FlagWhole) f.whole = true;
			}
			fields.push(f);
		}
	}
	return fields;
}

export function fxNumber(f, v) {
	const names = f.type === 'bool' ? ['off', 'on'] : f.choices;
	if (typeof v === 'boolean' && f.type === 'bool') return +v;
	if (names && typeof v === 'string') {
		const i = names.indexOf(v.toLowerCase());
		return i >= 0 ? i : null;
	}
	if (typeof v !== 'number' || Number.isNaN(v)) return null;
	v = clamp(v, f.min, f.max);
	if (f.whole) return f.min + f.step * Math.floor((v - f.min) / f.step + 0.5);
	return names ? Math.floor(v + 0.5) : v;
}
export const fxValue = (f, n) => (f.type === 'bool' ? n >= 0.5 : f.choices ? f.choices[n] : n);
