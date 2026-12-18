// A value's names on the Pi: the target name Lua gives it (src/lua/
// targets.lua: what a script, a CC, MIDI learn, a curve or osc.map moves)
// and its OSC address (osc.lua), from the editor's path for it (the
// state's: a performance file's, TGs from 0). The tooltips show them.
//
//   luaName('tg.0.compressor.threshold')        'tg1.compressor.threshold'
//   luaName('tg.0.voice_data.algorithm')         'tg1.voice.algorithm'
//   luaName('tg.0.voice_data.pitch_eg.rates.0')  'tg1.voice.pitch_eg.rate1'
//   luaName('tg.2.voice_data.ops.1.levels.3')    'tg3.op2.level4'
//   luaName('effects.reverb.size')               'reverb.size'
//   luaName(path, slot)    a wave's parameter (its slot, 1 or 2): opN.p1, opN.p2
//   luaName(other)         null (no target: a name, a file's own setting)
//   oscAddress('tg1.op2.level4')  '/tg/1/op2/level4'
//   oscAddress('reverb.size')     '/param/reverb/size'

// an envelope's rates.0 .. levels.3: rate1 .. level4
const eg = p => p.replace(/^(.*?)(rate|level)s\.(\d)$/, (_, pre, w, k) => `${pre}${w}${+k + 1}`);

export function luaName(path, slot) {
	let m = /^tg\.(\d+)\.voice_data\.ops\.(\d+)\.(.+)$/.exec(path);
	if (m) return `tg${+m[1] + 1}.op${+m[2] + 1}.${slot ? `p${slot}` : eg(m[3])}`;
	m = /^tg\.(\d+)\.voice_data\.(.+)$/.exec(path);
	if (m) return m[2] === 'name' ? null : `tg${+m[1] + 1}.voice.${eg(m[2])}`;
	m = /^tg\.(\d+)\.(.+)$/.exec(path);
	if (m) return `tg${+m[1] + 1}.${m[2]}`;
	m = /^effects\.(.+)$/.exec(path);
	return m ? m[1] : null;
}

export function oscAddress(name) {
	const m = /^tg(\d+)\.(.+)$/.exec(name);
	return m ? `/tg/${m[1]}/${m[2].replaceAll('.', '/')}` : `/param/${name.replaceAll('.', '/')}`;
}
