// The small texts of a described synth's cards (panel.js): in a title, what an envelope or an LFO moves, or how far
// the thing is that the voice waits for; under a control, that what it names is not here.
//
//   cardNotes({ core, state, preparing, t }) -> { note, listed }     widgets for render.js
//     core         described.js's; state: a scope; preparing: a flat state of the page's, "3" (a TG, from 0) -> prepare.js's
//                  state of what its voice names
//     note(what, root)       { source: "eg1", alone: it does something without a route }, or { prepared: true }
//     listed(field, path, control)   the control of a text that is one of a list, with what there is to say of it

import { el } from './el.js';

export function cardNotes({ core, state, preparing, t }) {
	const { routes, targets } = core;
	function moves(key, root, alone) {
		const box = el('span', 'cardnote');
		const value = path => state.get(`${root}.${path}`) ?? 'off';
		const show = () => {
			const moved = routes.filter(r => (value(r.source) === key || (r.by && value(r.by) === key)) && value(r.source) !== 'off' && targets.has(value(r.target)))
				.map(r => targets.get(value(r.target)).label);
			box.textContent = moved.length ? `moves ${[...new Set(moved)].join(', ')}` : alone ? '' : 'not used by a route';
			box.classList.toggle('none', !moved.length);
		};
		for (const r of routes) for (const p of [r.source, r.by, r.target]) if (p) state.watch(`${root}.${p}`, show);
		show();
		return box;
	}
	function prepared() {
		const box = el('span', 'cardnote');
		box.setAttribute('role', 'status');
		const show = () => {
			const now = preparing.get(`${t}`), making = now?.state === 'making';
			box.textContent = making ? `${now.loads ? 'loading' : 'making'} it… ${Math.round(100 * now.done)}%` : now?.state === 'failed' ? `not ${now.loads ? 'loaded' : 'made'}: ${now.why}` : '';
			box.classList.toggle('making', making);
			box.classList.toggle('bad', now?.state === 'failed');
		};
		state.also?.(preparing.watch(`${t}`, show));
		show();
		return box;
	}
	return {
		note: (what, root) => (what.source ? moves(what.source, root, what.alone) : prepared()),
		listed(field, path, control) {
			const text = el('p', 'listnote'), box = el('div', 'listed', control, text);
			const show = () => {
				const why = core.missing(field.path, state.get(path) ?? field.default);
				text.textContent = why ?? '';
				text.hidden = !why;
			};
			state.watch(path, show);
			show();
			return box;
		},
	};
}
