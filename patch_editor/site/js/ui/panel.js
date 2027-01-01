// A synth's part of the page, made of its description's rows (site/cores/NAME.json for the editor, the Pi's
// answer for the live page: src/lua/describe.lua has the form of both). What a group looks like follows from what
// is in it, so a synth has a panel with nothing written for it (notes/editor-cores.md, A panel made from the rows). A
// layout of its own (src/cores/NAME/editor/layout.json: src/cores/api.md) puts the cards in an order, and what is in them.
//
//   arrange(groups)         the cards of a voice's groups (rows.js's spread): [{ of: its group, key, label, items }], key being the group's name and
//                           number ("eg1"), and an item a row, or one of these, by shape:
//                             { form, stages, label }   the rows of a form of envelope (envelopes.js): a card of its own
//                                        if the voice's plain rows have it
//                             { lfo, label }        a shape and a rate (a DX7's: a wave and a speed): drawn over its rows
//                             { scaling, label }    a DX7's level by the key: drawn over its rows
//                             { routes, label }     numbered groups of a source, a target and a depth: one card
//                           (shapes.js has the four; what they refer to are rows)
//   pathIn(row)             a row's path in its voice ("osc1.level"), by its name
//   (in a layout an item may be these too: { bits, alone, path }, { setting }, { drawing }, { envelope: "env" },
//   { scaling: "env" }: api.md)
//   voiceTab(d)             { groups, parts, routes }: the layout's groups (layout.json's form) for the voice of the described
//                           synth d; and the parts that the Phone layout shows one at a time, [[id, label], ...];
//                           and the paths of each route's four
//   tgTab(tab, fields, labels)   the layout's TG tab with what is the synth's: the groups of the section tg alone,
//                           without what is not in fields (a Map by path), and with its own labels

import { Forms, formOf } from './envelopes.js';
import { spread } from './rows.js';
import { Rows as Scaling } from './scaling.js';
import { mapRefs, refsOf } from './shapes.js';

const isNumber = r => r?.kind === 'number' || r?.kind === 'real';
const row = (g, path, fits = () => true) => g.rows.find(r => r.path === path && fits(r));
const isRoute = g => g.n > 0 && row(g, 'source', r => r.choices) && row(g, 'target', r => r.choices) && row(g, 'depth', isNumber);

export function arrange(groups) {
	const out = [], routes = new Map();
	for (const g of groups.filter(g => g.rows.length)) {
		const card = (label, items, key = `${g.name}${g.n || ''}`) => out.push({ of: g, key, label, items });
		if (isRoute(g)) {
			if (!routes.has(g.name)) card('Routes', [{ routes: routes.set(g.name, []).get(g.name), label: 'Routes' }], g.name);
			routes.get(g.name).push(Object.fromEntries(['source', 'by', 'target', 'depth'].map(k => [k, row(g, k)])));
			continue;
		}
		const [shape, rate, fade] = ['shape', 'rate', 'fade'].map((name, i) => row(g, name) ?? row(g, ['wave', 'speed', 'delay'][i]));
		if (shape?.choices && isNumber(rate)) { card(g.label, [{ lfo: { shape, fade }, label: g.label }, ...g.rows]); continue; }
		const form = formOf(name => row(g, name, isNumber));
		if (!form) { card(g.label, g.rows); continue; }
		const stages = Forms[form].rows.map(name => row(g, name));
		const others = g.rows.filter(r => !stages.includes(r)), at = g.rows.indexOf(stages[0]);
		const scaled = Scaling.map(name => row(g, name));
		if (scaled.every(Boolean)) others.splice(others.indexOf(scaled[0]), 0, { scaling: Object.fromEntries(Scaling.map((name, i) => [name, scaled[i]])), label: 'Level by key' });
		if (g.name) {
			const before = others.filter(r => g.rows.slice(0, at).includes(r));
			card(g.label, [...before, { form, stages, label: g.label }, ...others.slice(before.length)]);
		} else {
			card(g.label, others);
			card('Envelope', [{ form, stages, label: 'Envelope' }], 'envelope');
		}
	}
	return out;
}

const VoiceRoot = 'tg.{tg}.voice_data', Few = 3;	// (up to this many cards are one part on a phone)
const Voice = 'tg{tg}.voice.';			// (how the name of each of a voice's rows begins)
export const pathIn = row => row.name.slice(Voice.length);

// The paths of the parameters that an item of a layout has
const pathsOf = it => (typeof it === 'string' ? [it] : it.row ? it.row.flatMap(pathsOf) : it.path ? [it.path] : it.setting || it.drawing ? [] : refsOf(it));

export function voiceTab(d) {
	// (a layout's short forms, as render.js has them)
	const made = it => (it.setting ? { path: `${d.name}.${it.setting}`, schema: 'tg', root: 'tg.{tg}' }
		: it.drawing ? { widget: 'drawing', name: it.drawing }
			: it);
	const groups = spread(d.groups);
	const sources = groups.find(isRoute)?.rows.find(r => r.path === 'source').choices ?? [];
	const cards = arrange(groups).map(({ of: g, key, label, items }) => ({ of: g, key, title: label, items: items.map(it => {
		// (a rate that a sync takes the place of)
		if (it.path === 'rate' && row(g, 'sync', r => r.choices?.includes('off'))) return { path: pathIn(it), when: { path: pathIn(row(g, 'sync')), is: 'off' } };
		// (one that does something only while another has a value)
		const one = mapRefs(it, pathIn), when = it.when && { path: pathIn(row(g, it.when.path)), is: it.when.is };
		return when ? { ...typeof one === 'string' ? { path: one } : one, when } : one;
	}) }));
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
				items: items?.map(it => (it.envelope ?? it.scaling ? cards.find(c => c.key === (it.envelope ?? it.scaling)).items.find(x => (it.envelope ? x.stages : x.scaling)) : it)) ?? card.items };
		});
		const set = new Set(put.flatMap(c => c.items.flatMap(it => it.setting ?? [])));
		const placed = new Set(put.flatMap(c => [...c.items.flatMap(pathsOf), ...c.header ? [c.header] : []]));
		const left = cards.map(c => ({ ...c, items: c.items.filter(it => (it.setting ? !set.has(it.setting) : pathsOf(it).some(p => !placed.has(p)))) })).filter(c => c.items.length);
		list = [...put, ...left.map(c => ({ ...c, title: put.some(p => p.key === c.key) ? `${c.title}: other` : c.title, part: layout.parts?.[0][0] }))];
	}
	const waits = groups.find(g => g.rows.some(r => r.list));		// (what such a text names has to be got ready)
	return {
		routes: cards.flatMap(c => c.items.flatMap(it => it.routes ?? [])),
		parts: layout?.parts ?? (list.length > Few ? list.map(c => [c.key || 'voice', c.title]) : [['voice', 'Voice']]),
		groups: list.map(({ key, title, items, part, rows, of: g, header }, i) => ({ title, schema: 'voice', root: VoiceRoot, area: g?.by ? 'array' : 'voice', rows, header, across: g?.by, called: g?.called && { group: g, n: g.n },
			part: part ?? (list.length > Few ? key || 'voice' : 'voice'),
			note: sources.includes(key) ? { source: key, alone: items.some(it => (it.path ?? it) === `${key}.pitch_depth`) } : waits && `${waits.name}${waits.n || ''}` === key ? { prepared: true } : undefined,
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
