// The routes of a described synth's voice (panel.js), two lines each: what its source gives moves a target (→) of each
// note by itself, as far as its depth; a second source may scale that (×). Only those that are used are shown; "Add a
// route" takes the next one. The live page has it too.
//
//   routes({ routes, targets, name }, state) -> element
//     routes     [{ source, by, target, depth }], each { path, label, choices, names, default, doc } (by: perhaps none), the
//                depth's a slider's spec (slider.js) with its path
//     targets    Map: a target's path -> { label, row } (panel.js's targetsOf)
//     name(path) a value's name on the Pi, for the depth's tooltip (undefined: names.js's)
//   state: a scope (state.js), if it may be taken away

import { scope } from '../state.js';
import { el } from './el.js';
import { slider } from './slider.js';

const Off = 'off';

export function routes({ routes: list, targets, name = () => undefined }, state) {
	const value = f => state.get(f.path) ?? f.default;
	const shownAs = (f, v) => targets.get(v)?.label ?? (v === Off ? 'none' : f.names?.[f.choices.indexOf(v)] ?? v.replaceAll('_', ' '));
	const fields = r => [r.source, r.by, r.target, r.depth].filter(Boolean);
	const used = r => fields(r).some(f => value(f) !== f.default);
	const first = f => f.choices.find(c => c !== Off);

	function pick(f, sign = '') {
		const select = el('select', 'pick');
		select.dataset.path = f.path;
		select.setAttribute('aria-label', f.label);
		if (f.doc) select.title = f.doc;
		select.append(...f.choices.map(c => new Option(sign + shownAs(f, c), c)));
		const show = () => { select.value = value(f); select.classList.toggle('none', value(f) === Off); };
		select.addEventListener('change', () => state.set(f.path, select.value));
		state.watch(f.path, show);
		show();
		return select;
	}
	function line(r, n) {
		const depth = el('div', 'depth'), out = el('button', 'out', '×');
		out.title = 'Take this route out';
		out.setAttribute('aria-label', `Take route ${n} out`);
		out.addEventListener('click', () => {
			state.begin(`route ${n} out`);
			for (const f of fields(r)) state.set(f.path, f.default);
			state.end();
		});
		// (in its target's units, as far as that goes; or as far as it is now)
		let on = null, was;
		const make = () => {
			const to = targets.get(value(r.target))?.row, now = Math.abs(value(r.depth));
			const most = Math.min(r.depth.max, Math.max(to ? to.max - to.min : r.depth.max, now));
			if (on && was === `${value(r.target)} ${most}`) return;
			was = `${value(r.target)} ${most}`;
			on?.stop();
			on = scope(state);
			depth.replaceChildren(slider({ ...r.depth, label: 'Depth', min: -most, max: most, unit: to?.unit, target: name(r.depth.path) }, on, r.depth.path));
		};
		make();
		state.watch(r.target.path, make);
		state.watch(r.depth.path, () => { if (Math.abs(value(r.depth)) > +depth.firstChild.getAttribute('aria-valuemax')) make(); });
		state.also?.(() => on.stop());
		return el('div', 'vroute', pick(r.source), pick(r.target, '→ '), out, r.by ? pick(r.by, '× ') : el('span'), depth);
	}

	const lines = list.map((r, i) => line(r, i + 1));
	const none = el('p', 'none', 'Nothing moves each note by itself yet. A route takes an envelope, an LFO, the velocity or a controller to a target.');
	const add = el('button', 'add', 'Add a route');
	const show = () => {
		const shown = list.map(used);
		lines.forEach((l, i) => { l.hidden = !shown[i]; });
		none.hidden = shown.includes(true);
		add.disabled = !shown.includes(false);
	};
	add.addEventListener('click', () => {
		const i = list.findIndex(r => !used(r));
		if (i < 0) return;
		const r = list[i];
		state.begin(`route ${i + 1}`);
		state.set(r.source.path, first(r.source));
		state.set(r.target.path, first(r.target));
		state.end();
		lines[i].querySelector('select').focus();
	});
	for (const r of list) for (const f of fields(r)) state.watch(f.path, show);
	show();
	return el('div', 'vroutes', none, ...lines, add);
}
