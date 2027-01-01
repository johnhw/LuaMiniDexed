// A synth's parameters as its description has them: groups of rows (src/lua/describe.lua; in site/cores/NAME.json for
// the editor, in the Pi's answer for the live page), and what a control is made of. Nothing here needs a page.
//
//   spread(groups, tg)      the groups one by one: one for each of a group that has a count, with n, which it is (else 0),
//                           and its label; each row with its name ("tg2.voice.osc1.level"; tg not given: {tg}) and default
//   fieldOf(row, path, def) a row as a field of the schema (schema.js); path and def: its name and default, if not given
//   specOf(field, item)     a field, and the layout's item for it, as the slider's spec (slider.js)
//   targetsOf(params)       what routes may move: Map path -> { label, row }, of [{ path, row, group }]

import { Formats, distance, rowText } from './formats.js';

// What number n of a group with called is, in a word or two, by its rows' values, get(path): "Kick", "Layer of 1",
// "Free" (corespec.lua's M.called, for the menus)
export function called(group, n, get) {
	const c = group.called;
	if (!c.sounds.some(p => get(p) >= 1)) return 'Free';
	const layer = get(c.layer);
	if (layer > 0 && layer !== n) return `Layer of ${layer}`;
	// the name that most of its keys have, the first of those
	const many = new Map(), from = get(c.from);
	let best = null;
	for (let key = from; key <= Math.max(from, get(c.to)); key++) {
		const name = c.names[key];
		if (!name) continue;
		many.set(name, (many.get(name) ?? 0) + 1);
		if (best === null || many.get(name) > many.get(best)) best = name;
	}
	return best ?? Formats.note(from);
}
// A card's title that says it: at(path) gives a row's place in the state, and its default. Pale while the part is off
export function showCalled(card, heading, group, n, at, state) {
	const title = heading.textContent, c = group.called, on = group.rows.some(r => r.path === 'on') ? ['on'] : [];
	const get = p => { const [path, def] = at(p); return state.get(path) ?? def; };
	const show = () => {
		const name = called(group, n, get);
		heading.textContent = `${title}: ${name}`;
		card.classList.toggle('off', name === 'Free' || (on.length > 0 && get('on') === false));
	};
	for (const p of new Set([c.from, c.to, c.layer, ...c.sounds, ...on])) state.watch(at(p)[0], show);
	show();
}

export function spread(groups, tg = '{tg}') {
	return groups.flatMap(g => Array.from({ length: g.count ?? 1 }, (_, i) => {
		const fill = s => s.replace('{tg}', tg).replace('{n}', i + 1);
		return { ...g, n: g.count ? i + 1 : 0, label: fill(g.label),
			rows: g.rows.map(r => ({ ...r, name: fill(g.prefix) + r.path, default: Array.isArray(r.default) ? r.default[i] : r.default })) };
	}));
}

const Steps = 100;		// a real number's, if its row gives none
export function fieldOf(row, path = row.name, def = row.default) {
	const f = { path, label: row.label, type: row.kind, default: def, choices: row.choices, names: row.names, doc: row.doc, size: row.size };
	if (row.min === undefined) return f;
	const step = row.step ?? (row.kind === 'number' ? 1 : row.log ? 1.05 : (row.max - row.min) / Steps);
	return { ...f, min: row.min, max: row.max, step, unit: distance(row), format: rowText(row), log: row.log };
}

// a path as words, for a field with no label: "note_filter.every" -> "Note filter every"
const words = path => {
	const s = path.replace(/[._]/g, ' ');
	return s[0].toUpperCase() + s.slice(1);
};
const RealStep = 0.1;		// a real number's step, if its field gives none

export function specOf(f, item = {}) {
	const spec = {
		label: item.label ?? f.label ?? words(f.path), default: f.default,
		min: f.min, max: f.max, least: item.least, step: f.step, unit: f.unit, log: f.log,
		format: item.format ?? f.format, expand: item.expand, toggle: item.toggle, labels: item.labels, hint: f.doc,
	};
	const names = item.names ?? f.names;
	switch (f.type) {
	case 'real':		// (a whole number's step is 1, the slider's own)
		return { ...spec, step: f.step ?? RealStep };
	case 'bool':
		return { ...spec, choices: ['off', 'on'], values: [false, true] };
	case 'choice': case 'response': case 'channel':		// (a channel's: the values, as channels.lua orders them)
		return { ...spec, choices: (names ?? f.choices).map(String), values: f.values ?? f.choices,
			hint: names ? [f.choices.join(', '), f.doc].filter(Boolean).join('\n') : f.doc };
	case 'list':		// (a text that is one of a list, or a name that is not here: f.shown (v))
		return { ...spec, choices: f.choices.map(f.shown), values: f.choices, custom: f.shown, expand: false };
	}
	return spec;
}

export function targetsOf(params) {
	const targets = new Map(), named = params.find(p => p.row.target)?.row.choices ?? [];
	const some = params.filter(p => named.includes(p.path));
	// (by its group too, only where another has its name)
	for (const p of some) targets.set(p.path, { row: p.row,
		label: p.group.name && some.some(q => q !== p && q.row.label === p.row.label) ? `${p.group.label} ${p.row.label}` : p.row.label });
	return targets;
}
