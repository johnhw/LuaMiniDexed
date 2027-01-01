// code.js (the core sampler): what the patch editor asks of a synth core that its description cannot say, as the Pi asks its
// code (lua/fonts.lua). What each part is: src/cores/api.md, The patch editor's part.

export const lists = {
	fonts: {
		label: 'Soundfont',
		keep: 60000,
		names: () => [''],		// (the card's files are the Pi's alone)
		without: 'the built-in font plays here',	// (for a WAV file too)
		dropped(name) {
			if (/\.sf2$/i.test(name)) return { value: name, to: `soundfonts/${name}` };
			if (/\.wav$/i.test(name)) return { value: `samples/${name}`, to: `samples/${name}` };
			if (/\.sfz$/i.test(name)) return { value: `soundfonts/${name}`, to: `soundfonts/${name}, with its WAV files beside it` };
			return null;
		},
		file: 'sampler.sf2',		// (files.txt: the font in the kernel, which is number 0 there)
		open: name => ['md_font_open', name],
		step: 'md_font_step',
		close: 'md_font_close',
		error: 'md_font_error',
	},
};

export const looks = {
	'font.file': v => (v === '' ? 'Built-in' : v.replace(/\/$/, '').replace(/^.*\//, '').replace(/\.[^.]*$/, '').replaceAll('_', ' ')),
	'font.program': v => `${v + 1}`,		// (as program changes are counted)
};
