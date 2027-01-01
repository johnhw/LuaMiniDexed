// drop.js: files dropped anywhere on the page, each taken as its Import takes it. (A dialog that is open has its own.)
//
//   dropZone({ where, take })
//     where(target)     which TG a file dropped there is for
//     take(files, t)    files: [{ name, bytes }]
//   kindOf(file)        'performance', 'tg', 'json' (neither), 'dx7' (a .syx), 'zip', 'sound' (a WAV, SoundFont or SFZ),
//                       'lua' or 'other'

import { isJSON } from './files.js';

export function kindOf({ name, bytes }) {
	const ext = /\.([^.]+)$/.exec(name)?.[1].toLowerCase();
	if (ext === 'zip') return 'zip';
	if (['wav', 'sf2', 'sfz'].includes(ext)) return 'sound';
	if (ext === 'lua') return 'lua';
	if (isJSON(bytes)) {
		try {
			const { kind } = JSON.parse(new TextDecoder().decode(bytes));
			return kind === 'performance' || kind === 'tg' ? kind : 'json';
		} catch { return 'json'; }
	}
	return ext === 'syx' || bytes[0] === 0xF0 ? 'dx7' : 'other';
}

export function dropZone({ where, take }) {
	const root = document.documentElement;
	const files = e => e.dataTransfer?.types.includes('Files') && !document.querySelector('dialog[open]');
	let clear = null;
	// (dragover comes all the time while a file is over the page: once it does not, the file has left)
	const over = on => {
		root.toggleAttribute('data-drop', on);
		clearTimeout(clear);
		if (on) clear = setTimeout(over, 300, false);
	};
	document.addEventListener('dragover', e => {
		if (!files(e)) return;
		e.preventDefault();
		e.dataTransfer.dropEffect = 'copy';
		over(true);
	});
	document.addEventListener('drop', async e => {
		if (!files(e)) return;
		e.preventDefault();
		over(false);
		const t = where(e.target);
		take(await Promise.all([...e.dataTransfer.files].map(async f => ({ name: f.name, bytes: new Uint8Array(await f.arrayBuffer()) }))), t);
	});
}
