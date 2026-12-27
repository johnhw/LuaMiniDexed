// The renderer: builds a tab from the layout (layout.json, written by
// hand) and the schema (schema.js), with one control for each value: the
// slider (slider.js) or, for text, the field (field.js). No parameter is
// known here: what a value is comes from the schema, where it goes from
// the layout.
//
// renderTab(tab, schema, state, vars, widgets) -> element
//   tab      one of the layout's tabs: { groups: [...], omit: { section: [paths] } }
//   vars     what names in braces stand for in the tab's roots and titles
//            (a TG tab: { tg: 0 }); a repeated group adds {i} (from 0) and
//            {n} (from 1)
//   widgets  what the page makes for an item's widget: { name: (item,
//            root, control) => element }; control is the item's slider,
//            if it has a path (the widget shows it, and more)
//
// A group: { title, schema (the section its paths are in: voice, op, tg),
//   root (the state's path its paths are under), area (where it goes:
//   the CSS places areas), repeat (that many, {i} 0.. and {n} 1.. in its
//   title and root), header (an item shown in its title; a bare path is
//   the On/Off toggle, HeaderToggle),
//   rest (true: it takes its section's fields the layout leaves out),
//   stack (a name: the groups of an area with the same one go one under
//   another, in one place of its grid, as .stack),
//   when: { path, is | not }
//   (the group shown only then, as an item's when),
//   rows (how many rows of its area's grid it takes),
//   part (what of the tab the Phone layout has it with: its element's data-part),
//   note (something small in its title, made by the page: widgets.note (note, root)),
//   items }
// An item: a path; or { path, label, format, expand, toggle, labels (a
//   toggle's text, off and on: ["Off", "On"]; else its label), names (the
//   choices' names to show, short: the state keeps the schema's values),
//   least (the least value but 0: slider.js),
//   weight (its share of a row), when: { path, is | not } (shown only
//   then) }; or
//   any with a path may have schema and root, if they are not its group's; or
//   { path, bits: ["Tri", ...], alone: [...] } (a choice whose place among its choices is a
//   sum of bits: a button for each, bits.js); or
//   { row: [items] } (side by side); or
//   { envelope: 'amp' | 'pitch', path } (the envelope, envelope.js, of
//   the fields path.rates.0 .. path.levels.3; path '' for none; range:
//   the field with a pitch envelope's range in octaves); or
//   { form: "adsr", stages: [attack, decay, sustain, release], label } (the drawing of an
//   envelope of that form, envelopes.js, and those fields' sliders under it); or
//   { lfo: { shape, rate, fade, ... } } (paths: the drawing of an LFO, lfo.js); or
//   { routes: [{ source, by, target, depth }, ...] } (paths: what moves each note,
//   a line each, routes.js); or
//   { widget: name, path } (the page's widget; with a path, it wraps
//   that value's slider); or
//   { heading } (a line of text).
// A tab: { name (its element is .tab.tab-NAME, for the CSS), title, omit,
//   groups, cards: { voice, tg } (how many groups those areas have, of a synth whose
//   panel is made for it: as many columns, css/layout.css) }.
// A field with params (the operator's wave) is followed by the chosen
// wave's parameters, made again when the wave changes.
// A section's fields the layout neither places nor omits are not lost:
// they go to its rest group, or to one made for them ("Other").

import { slider } from './slider.js';
import { Forms } from './envelopes.js';
import { envelope, sliderSpecs } from '../core/core.js';
import { bits } from './bits.js';
import { field } from './field.js';
import { lfoDrawing } from './lfo.js';
import { routes } from './routes.js';
import { Depends } from './formats.js';
import { luaName } from '../names.js';

const fill = (s, vars) => s.replace(/\{(\w+)\}/g, (_, k) => vars[k] ?? `{${k}}`);
const join = (root, path) => root ? `${root}.${path}` : path;
// a path as words, for a field with no label: "note_filter.every" -> "Note filter every"
const words = path => {
	const s = path.replace(/[._]/g, ' ');
	return s[0].toUpperCase() + s.slice(1);
};
// an envelope item's prefix: "pitch_eg." (or "" for none)
const eg = item => item.path ? `${item.path}.` : '';

const HeaderToggle = { label: 'On', labels: ['Off', 'On'], toggle: true };	// a header given as a path
const Across = 5;		// the groups side by side in a window of a common size (css/layout.css: 3 and 2)
const AcrossWide = 9;		// and in the Wide layout's
const RealStep = 0.1;		// a real number's step, if its field gives none

// A field and the layout's item as the slider's spec
function specOf(f, item) {
	const spec = {
		label: item.label ?? f.label ?? words(f.path), default: f.default,
		min: f.min, max: f.max, least: item.least, step: f.step, unit: f.unit, log: f.log,
		format: item.format ?? f.format, expand: item.expand, toggle: item.toggle, labels: item.labels, hint: f.doc,
	};
	switch (f.type) {
	case 'real':		// (a whole number's step is 1, the slider's own)
		spec.step = f.step ?? RealStep;
		break;
	case 'bool':
		spec.choices = ['off', 'on'];
		spec.store = 'bool';
		break;
	case 'choice': case 'response':
		spec.choices = f.choices;
		if (f.values) spec.values = f.values;
		else spec.store = 'name';
		if (item.names ?? f.names) {
			spec.values = f.values ?? f.choices;
			spec.choices = item.names ?? f.names;
			spec.hint = [f.choices.join(', '), spec.hint].filter(Boolean).join('\n');
		}
		break;
	case 'list':		// (a text that is one of a list, or a name that is not here: f.shown (v))
		spec.choices = f.choices.map(f.shown);
		spec.values = f.choices;
		spec.custom = f.shown;
		spec.expand = false;
		break;
	case 'channel':		// (its choices: the values, as channels.lua orders them)
		spec.choices = f.choices.map(String);
		spec.values = f.choices;
		break;
	}
	return spec;
}

export function renderTab(tab, schema, state, vars = {}, widgets = {}) {
	const el = document.createElement('div');
	el.className = `tab tab-${tab.name ?? 'main'}`;
	if (tab.cards) {
		const across = Math.min(Across - 2, tab.cards.voice);
		el.classList.add('fitted');
		el.classList.toggle('slim', across < Across - 2);
		// (Wide: all in a row; or, of more than that, two rows, with the TG's beside them)
		const all = tab.cards.voice > AcrossWide ? Math.ceil(tab.cards.voice / 2) : tab.cards.voice;
		el.classList.toggle('many', tab.cards.voice > AcrossWide);
		for (const [k, v] of Object.entries({ voice: across, tg: Across - across, 'voice-all': all, 'tg-all': tab.cards.voice > AcrossWide ? Math.ceil(tab.cards.tg / 2) : tab.cards.tg })) el.style.setProperty(`--${k}-cols`, v);
	}
	const areas = new Map();
	const area = name => {
		if (!areas.has(name)) {
			const a = document.createElement('div');
			a.className = `area area-${name}`;
			el.append(a);
			areas.set(name, a);
		}
		return areas.get(name);
	};

	// what the layout places, a set of paths for each section
	const used = new Map();
	const use = (section, path) => {
		if (!used.has(section)) used.set(section, new Set());
		used.get(section).add(path);
	};
	for (const [section, paths] of Object.entries(tab.omit ?? {})) for (const p of paths) use(section, p);
	const walk = (section, items) => {
		for (const it of items) {
			if (typeof it === 'string') use(section, it);
			else if (it.row) walk(section, it.row);
			else if (it.form) it.stages.forEach(p => use(section, p));
			else if (it.routes) it.routes.forEach(r => Object.values(r).forEach(p => use(section, p)));
			else if (it.lfo) continue;	// (its rows are items too)
			else if (it.envelope) for (const w of ['rates', 'levels'])
				for (let i = 0; i < 4; i++) use(section, `${eg(it)}${w}.${i}`);
			else if (it.path) use(it.schema ?? section, it.path);
		}
	};
	for (const g of tab.groups) walk(g.schema, [...(g.items ?? []), ...(g.header ? [g.header] : [])]);
	// the fields left out, by section
	const rest = new Map();
	for (const g of tab.groups) {
		if (rest.has(g.schema)) continue;
		const fields = [...schema.sections[g.schema].values()].filter(f => !used.get(g.schema)?.has(f.path));
		rest.set(g.schema, fields.map(f => f.path));
	}

	const unknown = text => {
		const bad = document.createElement('div');
		bad.className = 'unknown';
		bad.textContent = text;
		return bad;
	};

	// el shown only when w ({ path, is | not }, under root, in section s)
	// holds: its value (its default if not set) is, or is not, w's
	function showWhen(el, w, root, s) {
		const at = join(root, w.path);
		const show = () => {
			const v = state.get(at) ?? schema.sections[s].get(w.path)?.default;
			el.hidden = 'is' in w ? v !== w.is : v === w.not;
		};
		state.watch(at, show);
		show();
	}

	// one item: its control, under the group's root
	function control(item, s, root) {
		if (typeof item === 'string') item = { path: item };
		if (item.schema) [s, root] = [item.schema, fill(item.root, vars)];
		if (item.widget && !item.path) return widgets[item.widget]?.(item, root) ?? unknown(`no widget ${item.widget}`);
		if (item.heading) {
			const h = document.createElement('div');
			h.className = 'heading';
			h.textContent = item.heading;
			return h;
		}
		if (item.envelope) {
			const kind = item.envelope;
			const [rates, levels] = sliderSpecs(p => schema.sections[s].get(p), eg(item),
				kind === 'pitch' ? ' (50: no change)' : '');
			const at = eg(item) ? join(root, item.path) : root;
			const range = item.range && { path: join(root, item.range), default: schema.sections[s].get(item.range).default };
			return envelope({ kind, label: item.label, rates, levels, range }, state, at);
		}
		if (item.form) {
			const stages = item.stages.map(p => {
				const f = schema.sections[s].get(p);
				return { ...specOf(f, {}), path: join(root, p), control: control(p, s, root) };
			});
			return Forms[item.form].draw({ label: item.label, stages }, state);
		}
		const fieldAt = p => { const f = schema.sections[s].get(p); return f && { ...f, path: join(root, p) }; };
		if (item.lfo) return lfoDrawing({ label: item.label, shape: fieldAt(item.lfo.shape), fade: item.lfo.fade && fieldAt(item.lfo.fade) }, state);
		if (item.routes) {
			return routes({ targets: schema.targets, routes: item.routes.map(r => ({ source: fieldAt(r.source), by: r.by && fieldAt(r.by), target: fieldAt(r.target),
				depth: { ...specOf(schema.sections[s].get(r.depth), {}), path: join(root, r.depth) } })) }, state);
		}
		if (item.row) {
			const row = document.createElement('div');
			row.className = 'row';
			// each item's share of the width: its weight (default 1)
			row.style.gridTemplateColumns = item.row.map(it => `minmax(0, ${it.weight ?? 1}fr)`).join(' ');
			for (const it of item.row) row.append(control(it, s, root));
			if (item.when) showWhen(row, item.when, root, s);
			return row;
		}
		const f = schema.sections[s].get(item.path);
		if (!f) return unknown(`not in the schema: ${s}.${item.path}`);
		const spec = specOf(f, item);
		const get = p => {
			const v = state.get(join(root, p));
			return v === undefined ? schema.sections[s].get(p)?.default : v;
		};
		spec.get = get;
		spec.depends = (Depends[spec.format] ?? []).map(p => join(root, p));
		const path = join(root, f.path);
		let c = item.bits ? bits({ ...spec, choices: f.choices, bits: item.bits, alone: item.alone }, state, path) : f.type === 'text' || f.type === 'string'
			? field({ ...spec, size: f.size ?? 64 }, state, path)
			: slider(spec, state, path);
		if (f.params) c = withParams(c, root, get);
		if (f.type === 'list' && widgets.listed) c = widgets.listed(f, path, c);
		if (item.widget) c = widgets[item.widget]?.(item, root, c) ?? c;
		if (item.when) showWhen(c, item.when, root, s);
		return c;
	}

	// the wave and the chosen one's parameters, under it
	function withParams(c, root, get) {
		const box = document.createElement('div');
		box.className = 'params';
		const params = document.createElement('div');
		params.className = 'items';
		const make = () => {
			const w = schema.waves.get(get('wave'));
			params.replaceChildren(...(w?.params ?? []).map(p =>
				slider({ label: p.label, min: p.min, max: p.max, default: p.default,
					target: luaName(join(root, p.path), p.slot) }, state, join(root, p.path))));
		};
		state.watch(join(root, 'wave'), make);
		make();
		box.append(c, params);
		return box;
	}

	function group(g, i) {
		const v = { ...vars, i, n: i + 1 };
		const root = fill(g.root ?? '', v);
		const sec = document.createElement('section');
		sec.className = 'group';
		const head = document.createElement('div');
		head.className = 'title';
		const h = document.createElement('h2');
		h.textContent = fill(g.title ?? '', v);
		head.append(h);
		if (g.header) head.append(control(typeof g.header === 'string' ? { ...HeaderToggle, path: g.header } : g.header, g.schema, root));
		if (g.note) head.append(widgets.note?.(g.note, root) ?? '');
		if (g.part) sec.dataset.part = g.part;
		if (g.rows) sec.style.setProperty('--rows', g.rows);
		const items = document.createElement('div');
		items.className = 'items';
		const list = [...(g.items ?? []), ...(g.rest ? rest.get(g.schema) : [])];
		for (const it of list) items.append(control(it, g.schema, root));
		sec.append(head, items);
		if (g.when) showWhen(sec, g.when, root, g.schema);
		return sec;
	}

	// a group in its area, or in its stack there
	const stacks = new Map();
	const place = (g, sec) => {
		const a = area(g.area ?? 'main');
		if (!g.stack) { a.append(sec); return; }
		const key = `${g.area ?? 'main'} ${g.stack}`;
		if (!stacks.has(key)) {
			const st = document.createElement('div');
			st.className = 'stack';
			if (g.part) st.dataset.part = g.part;
			a.append(st);
			stacks.set(key, st);
		}
		stacks.get(key).append(sec);
	};
	for (const g of tab.groups) {
		const n = g.repeat ?? 1;
		for (let i = 0; i < n; i++) place(g, group(g, i));
	}
	// a section's fields left out, with no rest group: "Other"
	for (const [s, paths] of rest) {
		if (!paths.length || tab.groups.some(g => g.rest && g.schema === s)) continue;
		const g = tab.groups.find(g => g.schema === s && !g.repeat);
		if (!g) continue;
		area('other').append(group({ title: `Other (${s})`, schema: s, root: g.root, items: paths }, 0));
	}
	return el;
}
