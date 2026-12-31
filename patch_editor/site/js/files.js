// files.js: the person's files, in and out: one picked (a JSON file of
// the editor's format, or a DX7 file), one saved (downloaded). What is
// wrong with one is said (an alert), and nothing is done with it.
//
//   pickFile(accept)          the file picked: { name, bytes }, or null
//   isJSON(bytes)             a JSON file (not a DX7 one)
//   bankName(file)            a bank's name from its file's:
//                             "000005_mybank.syx" is mybank
//   download(blob, name, ext)
//   const io = fileIO(files, voices)    files: perffile.js's; voices: core.voices
//     io.fromJSON(file, kind)        a JSON file of kind, read: its value
//                                    (the edit, or a TG of it), or null
//     io.saveFile(kind, body, name)  a JSON file of kind
//     io.saveDX7(voices, name)       a DX7 file of voices (one, a single voice dump; more, a bank),
//                                    if what it leaves out is all right with the person. voices:
//                                    [{ voice, what: which it is, '' for the only one, also: what else
//                                    is lost with it (dexed.js's tgLost), not: why there is none }]
//     io.leftOut(voices), io.dx7File(voices)   its two halves: what it leaves out, a text a line;
//                                    and the file's bytes

// a file the person picks: { name, bytes }, or null
export function pickFile(accept) {
	return new Promise(resolve => {
		const input = Object.assign(document.createElement('input'), { type: 'file', accept });
		input.addEventListener('change', async () => {
			const file = input.files[0];
			resolve(file ? { name: file.name, bytes: new Uint8Array(await file.arrayBuffer()) } : null);
		});
		input.addEventListener('cancel', () => resolve(null));
		input.click();
	});
}
export const isJSON = bytes => /^\s*\{/.test(new TextDecoder().decode(bytes.subarray(0, 64)));
export function download(blob, name, ext) {
	const a = Object.assign(document.createElement('a'), {
		href: URL.createObjectURL(blob),
		download: `${String(name).trim().replace(/[\\/:*?"<>|]+/g, '_') || 'untitled'}.${ext}`,
	});
	a.click();
	setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
export const bankName = file => file.replace(/\.[^.]*$/, '').replace(/^\d+_/, '') || file;

export function fileIO(files, DX7) {
	// a JSON file of kind, read: its value (the edit, or a TG of it); null if
	// it is not one (said). What was not valid is said, and its default used.
	function fromJSON(file, kind) {
		let got;
		try {
			got = files.read(new TextDecoder().decode(file.bytes), kind);
		} catch (e) {
			alert(`${file.name} is ${e.message}.`);
			return null;
		}
		const said = got.warnings.length ? [`not valid, the default used:\n\n  ${got.warnings.join('\n  ')}`] : [];
		if (got.note) said.push(got.note);
		if (said.length) alert(`${file.name}: ${said.join('\n\n')}`);
		return got.value;
	}
	function saveFile(kind, body, name) {
		download(new Blob([files.text(kind, body)], { type: 'application/json' }), name, 'json');
	}
	const leftOut = voices => voices.flatMap(({ voice, what, also = [], not }) => {
		const lost = not ? [not] : [...DX7.lost(voice), ...also];
		return what && lost.length ? [`${what}: ${lost.join('; ')}`] : lost;	// (a line a voice, in a bank)
	});
	const dx7File = voices => (voices.length === 1 ? DX7.toSysex(DX7.fromTable(voices[0].voice).bytes, 1)
		: DX7.toBank(voices.map(v => v.voice), 1));
	function saveDX7(voices, name) {
		const lost = leftOut(voices);
		if (lost.length && !confirm(`A DX7 file holds only what a DX7 has. This one leaves out:\n\n  ${lost.join('\n  ')}\n\nExport it all the same?`)) return;
		try {
			download(new Blob([dx7File(voices)], { type: 'application/octet-stream' }), name, 'syx');
		} catch (e) {
			alert(`Not exported: ${e.message}`);
		}
	}
	return { fromJSON, saveFile, saveDX7, leftOut, dx7File };
}
