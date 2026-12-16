// The patch selector: a bank, and a voice of it, to put in a TG. Picking
// one sets the TG's voice to it (one undo step). The banks are the
// session's (the ROM now; DX7 banks loaded later), not the edit's.
//
//   patchSelector(banks, state, root) -> element
//     banks   [{ name, voices: [voice table, ...] }, ...]
//     root    the TG's voice (tg.N.voice_data)
//   setTree(state, path, value)   sets every value under path to value's,
//     one leaf at a time (so what shows each hears of it): a leaf value
//     has not is set to undefined (its default)
//
// The selector shows the voice the TG has: the bank's voice it equals, or,
// once edited, its name with "(edited)".

// path -> value of each leaf under o (arrays by index)
function leaves(o, prefix, out = new Map()) {
	if (o !== null && typeof o === 'object')
		for (const [k, v] of Object.entries(o)) leaves(v, prefix ? `${prefix}.${k}` : k, out);
	else if (o !== undefined) out.set(prefix, o);
	return out;
}

export function setTree(state, path, value) {
	const old = leaves(state.get(path), path), now = leaves(value, path);
	for (const [p, v] of now) state.set(p, v);
	for (const p of old.keys()) if (!now.has(p)) state.set(p, undefined);
}

const same = (a, b) => {
	if (a.size !== b.size) return false;
	for (const [k, v] of a) if (b.get(k) !== v) return false;
	return true;
};

export function patchSelector(banks, state, root) {
	const el = document.createElement('div');
	el.className = 'patch';
	const bank = document.createElement('select');
	bank.setAttribute('aria-label', 'Bank');
	const voice = document.createElement('select');
	voice.setAttribute('aria-label', 'Voice');
	el.append(bank, voice);
	bank.append(...banks.map((b, i) => new Option(b.name, i)));
	// each bank's voices, as leaves, to find the one the TG has
	const known = banks.map(b => b.voices.map(v => leaves(v, '')));

	const edited = new Option('', 'edited');
	function fill(b) {
		voice.replaceChildren(edited, ...banks[b].voices.map((v, i) =>
			new Option(`${String(i + 1).padStart(2)}  ${v.name}`, i)));
	}
	function sync() {
		const now = leaves(state.get(root), '');
		for (const [b, list] of known.entries()) {
			const i = list.findIndex(v => same(v, now));
			if (i < 0) continue;
			if (+bank.value !== b || voice.options.length === 1) { bank.value = b; fill(b); }
			voice.value = i;
			edited.hidden = true;
			return;
		}
		edited.hidden = false;
		edited.textContent = `${state.get(`${root}.name`) ?? ''} (edited)`;
		voice.value = 'edited';
	}
	bank.addEventListener('change', () => { fill(+bank.value); sync(); });
	voice.addEventListener('change', () => {
		if (voice.value === 'edited') return;
		const v = banks[+bank.value].voices[+voice.value];
		state.begin(`voice: ${v.name}`);
		setTree(state, root, structuredClone(v));
		state.end();
	});

	fill(0);
	let queued = false;
	state.watch('*', (v, path) => {
		if (queued || !(path === root || path.startsWith(`${root}.`))) return;
		queued = true;
		requestAnimationFrame(() => { queued = false; sync(); });
	});
	sync();
	return el;
}
