// A text value: the voice's name. field(spec, state, path); spec:
//   label            what it is called
//   size             the most characters (a voice name: 10)
// Only the characters a DX7 shows are kept (ASCII 32 to 126). Enter or
// leaving it sets the state (one undo step); Escape puts it back.

export function field(spec, state, path) {
	const el = document.createElement('label');
	el.className = 'field';
	el.dataset.path = path;
	const label = document.createElement('span');
	label.className = 'label';
	label.textContent = spec.label;
	const input = document.createElement('input');
	input.maxLength = spec.size ?? 10;
	input.spellcheck = false;
	el.append(label, input);

	const show = () => { input.value = state.get(path) ?? spec.default ?? ''; };
	const clean = s => s.replace(/[^\x20-\x7e]/g, '').slice(0, input.maxLength);
	input.addEventListener('input', () => {
		const c = clean(input.value);
		if (c !== input.value) input.value = c;
	});
	input.addEventListener('change', () => state.set(path, clean(input.value)));
	input.addEventListener('keydown', e => {
		if (e.key === 'Enter') input.blur();
		else if (e.key === 'Escape') { show(); input.blur(); }
	});
	state.watch(path, show);
	show();
	return el;
}
