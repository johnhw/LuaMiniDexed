// A synth's part of the page, made of its description's rows (site/cores/NAME.json for the editor, the Pi's
// answer for the live page: src/lua/describe.lua has the form of both). What a group looks like follows from what
// is in it, so a synth has a panel with nothing written for it (notes/editor-cores.md, A panel made from the rows).
//
//   arrange(groups)         the cards of a voice's groups, [{ name, n, label, rows }] (n: which of a group with a
//                           count, or 0): [{ of: its group, label, items }], an item being a row or
//                           { adsr: [four rows], label }. By shape: rows named attack, decay, sustain and release
//                           are an envelope, which is a card of its own if the voice's plain rows have it
//   stepOf(row)             a number's step, if its row gives none too
//   fieldOf(row, path, def) a row as a field of the schema (render.js)
//   voiceTab(d)             the layout's groups (layout.json's form) for the voice of the described synth d
//   tgTab(tab, fields, labels)   the layout's TG tab with what is the synth's: the groups of the section tg alone,
//                           without what is not in fields (a Map by path), and with its own labels

const Stages = ['attack', 'decay', 'sustain', 'release'];

export function arrange(groups) {
	return groups.filter(g => g.rows.length).flatMap(g => {
		const four = Stages.map(s => g.rows.find(r => r.path === s && (r.kind === 'number' || r.kind === 'real')));
		if (four.includes(undefined)) return [{ of: g, label: g.label, items: g.rows }];
		const others = g.rows.filter(r => !four.includes(r)), at = g.rows.indexOf(four[0]);
		if (g.name) {
			const before = others.filter(r => g.rows.indexOf(r) < at);
			return [{ of: g, label: g.label, items: [...before, { adsr: four, label: g.label }, ...others.slice(before.length)] }];
		}
		return [{ of: g, label: g.label, items: others }, { of: g, label: 'Envelope', items: [{ adsr: four, label: 'Envelope' }] }];
	});
}

const Steps = 100;		// a real number's, if its row gives none
export const stepOf = row => row.step ?? (row.kind === 'number' ? 1 : row.log ? 1.05 : (row.max - row.min) / Steps);

export function fieldOf(row, path, def) {
	const f = { path, label: row.label, type: row.kind, default: def, choices: row.choices, doc: row.doc };
	if (row.min !== undefined) Object.assign(f, { min: row.min, max: row.max, step: stepOf(row), unit: row.unit, log: row.log });
	return f;
}

const VoiceRoot = 'tg.{tg}.voice_data';
export function voiceTab(d) {
	const fill = (s, n) => s.replace('{n}', n);
	const groups = d.groups.flatMap(g => Array.from({ length: g.count ?? 1 }, (_, i) => ({ ...g, n: g.count ? i + 1 : 0, label: fill(g.label, i + 1) })));
	return arrange(groups).map((card, i) => {
		const prefix = fill(card.of.prefix, card.of.n).replace('tg{tg}.voice.', '');
		const items = card.items.map(it => (it.adsr ? { adsr: it.adsr.map(r => prefix + r.path), label: it.label } : prefix + it.path));
		return { title: card.label, schema: 'voice', root: VoiceRoot, area: 'voice',
			items: i === 0 ? [{ widget: 'patch' }, 'name', ...items] : items };
	});
}

export function tgTab(tab, fields, labels = {}) {
	const fit = it => {
		if (typeof it === 'string') return fields.has(it) ? (labels[it] ? { path: it, label: labels[it] } : it) : null;
		if (it.row) {
			const row = it.row.map(fit).filter(Boolean);
			return row.length ? { ...it, row } : null;
		}
		if (!it.path) return it;
		return fields.has(it.path) ? { ...it, label: labels[it.path] ?? it.label } : null;
	};
	const groups = tab.groups.filter(g => g.schema === 'tg').flatMap(g => {
		const items = g.items.map(fit).filter(Boolean);
		return items.length && !(g.header && !fit(g.header)) ? [{ ...g, items }] : [];
	});
	return { ...tab, groups };
}
