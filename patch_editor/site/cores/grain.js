// code.js (the core grain): what the patch editor asks of a synth core that its description cannot say, as the Pi asks its
// code (lua/clips.lua, which this is written after; the golden vectors compare the two). What each part is:
// src/cores/api.md, The patch editor's part.

export const lists = {
	clips: {
		label: 'Sound',
		keep: 30000,
		names: () => [''],		// (the card's files are the Pi's alone)
		without: 'a plain tone plays here',
		dropped: name => (/\.wav$/i.test(name) ? { value: name, to: `samples/${name}` } : null),
		key: (file, get) => (file !== '' ? file : `/${get('shape')}`),
		// place(name, v): where v is among the choices of a parameter of the group
		open: (key, place) => ['md_clip_shape', Math.max(0, place('shape', key.slice(1)))],
		step: 'md_clip_step',
		close: 'md_clip_close',
		error: 'md_clip_error',
	},
};

// (how: the page's ways to show a number)
export const looks = {
	'sound.file': v => (v === '' ? 'None' : v.replace(/^.*\//, '').replace(/\.[^.]*$/, '').replaceAll('_', ' ')),
	'sound.root': (v, how) => (v === 0 ? 'Its Own' : how.note(v)),
	'env.breakpoint': (v, how) => how.note(v + 21),		// (0: A-1, as the DX7 has it)
};
