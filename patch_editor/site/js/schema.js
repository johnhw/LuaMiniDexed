// The schema (schema.json, made from the Pi's Lua by
// tools/export-editor-schema.lua), completed from the engine: a voice
// byte's range is the engine's (ed_voice_byte_max), so a field with byte
// gets min = shift and max = the byte's largest + shift.
//
//   const schema = await loadSchema(url, engine)   engine: the wasm module
//   schema.sections.op.get('rates.0')             a field, by its path
//   schema.waves.get('W5')                        a wave and its params

export async function loadSchema(url, engine) {
	const raw = await (await fetch(url)).json();
	return completeSchema(raw, engine);
}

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
	const waves = new Map(raw.waves.map(w => [w.name, w]));
	return { sections, waves, raw };
}
