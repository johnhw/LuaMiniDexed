// A synth's part of the page, made of its description's rows (site/cores/NAME.json for the editor, the Pi's
// answer for the live page: src/lua/describe.lua has the form of both). What a group looks like follows from what
// is in it, so a synth has a panel with nothing written for it (notes/editor-cores.md, A panel made from the rows). A
// layout of its own (src/cores/NAME/editor/layout.json: src/cores/api.md) puts the cards in an order, and what is in them.
//
//   arrange(groups)         the cards of a voice's groups, [{ name, n, label, rows }] (n: which of a group with a
//                           count, or 0): [{ of: its group, key, label, items }], key being the group's name and
//                           number ("eg1"), and an item a row, or one of these, by shape:
//                             { form, stages: [rows], label }   the rows of a form of envelope (envelopes.js: attack,
//                                        decay, sustain, release): drawn; a card of its own if the voice's plain rows have it
//                             { lfo: its group, label }      a shape and a rate: drawn over its rows
//                             { routes: [groups], label }    numbered groups of a source, a target and a depth:
//                                        one card with a line for each
//   stepOf(row)             a number's step, if its row gives none too
//   fieldOf(row, path, def) a row as a field of the schema (render.js)
//   targetsOf(params)       what routes may move: Map path -> { label, row }, of [{ path, row, group }]
//   (in a layout an item may be these too: { bits, alone, path }, { setting }, { drawing }, { envelope: "env" }: api.md)
//   voiceTab(d)             { groups, parts, routes }: the layout's groups (layout.json's form) for the voice of the described
//                           synth d; and the parts that the Phone layout shows one at a time, [[id, label], ...];
//                           and the paths of each route's four
//   tgTab(tab, fields, labels)   the layout's TG tab with what is the synth's: the groups of the section tg alone,
//                           without what is not in fields (a Map by path), and with its own labels

import { Forms, formOf } from './envelopes.js';

const isNumber = r => r?.kind === 'number' || r?.kind === 'real';
const row = (g, path, fits = () => true) => g.rows.find(r => r.path === path && fits(r));
const isRoute = g => g.n > 0 && row(g, 'source', r => r.choices) && row(g, 'target', r => r.choices) && row(g, 'depth', isNumber);

export function arrange(groups) {
	const out = [], routes = new Map();
	for (const g of groups.filter(g => g.rows.length)) {
		const card = (label, items, key = `${g.name}${g.n || ''}`) => out.push({ of: g, key, label, items });
		if (isRoute(g)) {
			if (routes.has(g.name)) { routes.get(g.name).push(g); continue; }
			routes.set(g.name, [g]);
			card('Routes', [{ routes: routes.get(g.name), label: 'Routes' }], g.name);
			continue;
		}
		if (row(g, 'shape', r => r.choices) && row(g, 'rate', isNumber)) { card(g.label, [{ lfo: g, label: g.label }, ...g.rows]); continue; }
		const form = formOf(name => row(g, name, isNumber));
		if (!form) { card(g.label, g.rows); continue; }
		const stages = Forms[form].rows.map(name => row(g, name));
		const others = g.rows.filter(r => !stages.includes(r)), at = g.rows.indexOf(stages[0]);
		if (g.name) {
			const before = others.filter(r => g.rows.indexOf(r) < at);
			card(g.label, [...before, { form, stages, label: g.label }, ...others.slice(before.length)]);
		} else {
			card(g.label, others);
			card('Envelope', [{ form, stages, label: 'Envelope' }], 'envelope');
		}
	}
	return out;
}

const Steps = 100;		// a real number's, if its row gives none
export const stepOf = row => row.step ?? (row.kind === 'number' ? 1 : row.log ? 1.05 : (row.max - row.min) / Steps);

export function fieldOf(row, path, def) {
	const f = { path, label: row.label, type: row.kind, default: def, choices: row.choices, names: row.names, doc: row.doc, size: row.size };
	if (row.min !== undefined) Object.assign(f, { min: row.min, max: row.max, step: stepOf(row), unit: row.unit, log: row.log });
	return f;
}

export function targetsOf(params) {
	const targets = new Map(), named = params.find(p => p.row.target)?.row.choices ?? [];
	const some = params.filter(p => named.includes(p.path));
	// (by its group too, only where another has its name)
	for (const p of some) targets.set(p.path, { row: p.row,
		label: p.group.name && some.some(q => q !== p && q.row.label === p.row.label) ? `${p.group.label} ${p.row.label}` : p.row.label });
	return targets;
}

const VoiceRoot = 'tg.{tg}.voice_data', Few = 3;	// (up to this many cards are one part on a phone)
export const prefixOf = g => g.prefix.replace('{n}', g.n || '').replace('tg{tg}.voice.', '');

// The parameters that an item of a card has
function pathsOf(it) {
	if (it === null || it === undefined) return [];
	if (typeof it === 'string') return [it];
	if (it.row) return it.row.flatMap(pathsOf);
	return it.stages ?? it.routes?.flatMap(r => Object.values(r)) ?? (it.path ? [it.path] : []);
}

export function voiceTab(d) {
	// (a layout's short forms, as render.js has them)
	const made = it => (it.setting ? { path: `${d.name}.${it.setting}`, schema: 'tg', root: 'tg.{tg}' }
		: it.drawing ? { widget: 'drawing', name: it.drawing }
			: it);
	const fill = (s, n) => s.replace('{n}', n);
	const groups = d.groups.flatMap(g => Array.from({ length: g.count ?? 1 }, (_, i) => ({ ...g, n: g.count ? i + 1 : 0, label: fill(g.label, i + 1) })));
	const sources = groups.find(isRoute)?.rows.find(r => r.path === 'source').choices ?? [];
	const cards = arrange(groups).map(({ of: g, key, label, items }) => {
		const at = r => prefixOf(g) + r.path;
		return { key, title: label, items: items.map(it => {
			if (it.form) return { ...it, stages: it.stages.map(at) };
			if (it.lfo) return { lfo: Object.fromEntries(g.rows.map(r => [r.path, at(r)])), label: it.label };
			if (it.routes) return { routes: it.routes.map(r => Object.fromEntries(r.rows.map(x => [x.path, prefixOf(r) + x.path]))), label: it.label };
			// (a rate that a sync takes the place of)
			if (it.path === 'rate' && row(g, 'sync', r => r.choices?.includes('off'))) return { path: at(it), when: { path: `${prefixOf(g)}sync`, is: 'off' } };
			return at(it);
		}) };
	});

	if (d.settings.length) cards.splice(1, 0, { key: 'settings', title: d.label, items: d.settings.map(r => ({ setting: r.path })) });

	// in the synth's own order, if it has one; what that does not place comes after
	let list = cards;
	const { layout } = d;
	if (layout) {
		// (one for a group with a count, "osc", is for each of it: {n} in it is which)
		const each = layout.groups.flatMap(g => {
			const { count } = d.groups.find(x => x.name === g.group && x.count) ?? {};
			return count && !cards.some(c => c.key === g.group) ? Array.from({ length: count }, (_, i) => JSON.parse(JSON.stringify({ ...g, group: g.group + (i + 1) }).replaceAll('{n}', i + 1))) : [g];
		});
		const put = each.map(({ group, items, title, ...rest }) => {
			const card = cards.find(c => c.key === group) ?? (items?.every(it => it.drawing) && { key: group });
			if (!card) throw new Error(`its layout: no group ${group}`);
			return { ...card, ...rest, title: title ?? card.title,
				items: items?.map(it => (it.envelope ? cards.find(c => c.key === it.envelope).items.find(x => x.form) : it)) ?? card.items };
		});
		const set = new Set(put.flatMap(c => c.items.flatMap(it => it.setting ?? [])));
		const placed = new Set(put.flatMap(c => c.items.flatMap(pathsOf)));
		const left = cards.map(c => ({ ...c, items: c.items.filter(it => (it.setting ? !set.has(it.setting) : pathsOf(it).some(p => !placed.has(p)))) })).filter(c => c.items.length);
		list = [...put, ...left.map(c => ({ ...c, title: put.some(p => p.key === c.key) ? `${c.title}: other` : c.title, part: layout.parts?.[0][0] }))];
	}
	const making = d.groups.flatMap(g => g.rows).some(r => r.made) && groups.find(g => g.rows.some(r => r.list));
	return {
		routes: cards.flatMap(c => c.items.flatMap(it => it.routes ?? [])),
		parts: layout?.parts ?? (list.length > Few ? list.map(c => [c.key || 'voice', c.title]) : [['voice', 'Voice']]),
		groups: list.map(({ key, title, items, part, stack, rows }, i) => ({ title, schema: 'voice', root: VoiceRoot, area: 'voice', stack, rows,
			part: part ?? (list.length > Few ? key || 'voice' : 'voice'),
			note: sources.includes(key) ? { source: key } : making && prefixOf(making) === `${key}.` ? { prepared: true } : undefined,
			items: [...i === 0 ? [{ widget: 'patch' }, 'name'] : [], ...items.map(made)] })),
	};
}

export function tgTab(tab, fields, labels = {}) {
	const fit = it => {
		if (typeof it === 'string') return fields.has(it) ? (labels[it] ? { path: it, label: labels[it] } : it) : null;
		if (it.row) {
			const row = it.row.map(fit).filter(Boolean);
			// (a synth's own words are longer than the DX7's)
			if (it.row.some(x => labels[x.path])) for (const x of row) x.weight = labels[x.path] ? 1.4 : 2;
			return row.length ? { ...it, row } : null;
		}
		if (!it.path) return it;
		return fields.has(it.path) ? { ...it, label: labels[it.path] ?? it.label } : null;
	};
	const groups = tab.groups.filter(g => g.schema === 'tg').flatMap(g => {
		const items = g.items.map(fit).filter(Boolean);
		return items.length && !(g.header && !fit(g.header)) ? [{ ...g, items, part: 'tg' }] : [];
	});
	return { ...tab, groups };
}
