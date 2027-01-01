// code.js (the core pad): what the patch editor asks of a synth core that its description cannot say, as the Pi asks its
// code (lua/samples.lua, which this is written after; the golden vectors compare the two). What each part is:
// src/cores/api.md, The patch editor's part.

// What a wave is made with, in the order of the C++'s TWaveSpec, and what is one there
const Fields = [['shape'], ['place', 0.01], ['root'], ['bandwidth'], ['spread', 0.01], ['stretch', 0.001],
	['tilt'], ['odd', 0.01], ['formants', 0.01]];

export const lists = {
	samples: {
		label: 'Wave',
		keep: 10000,
		names: () => [''],		// (the card's files are the Pi's alone)
		without: 'a plain wave plays here',
		dropped: name => (/\.wav$/i.test(name) ? { value: name, to: `samples/${name}` } : null),
		key(file, get) {
			const parts = Fields.map(([name]) => ((file !== '' && name === 'shape') || (file === '' && (name === 'place' || name === 'root')) ? '-' : get(name)));
			return `${file !== '' ? file : `/${get('shape')}`}\n${parts.join(' ')}`;
		},
		// place(name, v): where v is among the choices of a parameter of the group
		open(key, place) {
			const words = key.split('\n')[1].split(' ');
			const spec = words.map((w, i) => (i === 0 ? Math.max(0, place('shape', w)) : (Number(w) || 0) * (Fields[i][1] ?? 1)));
			return ['md_wave_open', null, Float32Array.from(spec), spec.length];
		},
		step: 'md_wave_step',
		close: 'md_wave_close',
		error: 'md_wave_error',
	},
};

// (how: the page's ways to show a number)
export const looks = {
	'wave.file': v => (v === '' ? 'None' : v.replace(/^.*\//, '').replace(/\.[^.]*$/, '').replaceAll('_', ' ')),
	'wave.root': (v, how) => (v === 0 ? 'Found' : how.note(v)),
	'env.breakpoint': (v, how) => how.note(v + 21),		// (0: A-1, as the DX7 has it)
};
