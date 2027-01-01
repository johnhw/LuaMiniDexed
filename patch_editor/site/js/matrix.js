// The live page's Matrix tab: the performance's modulation on the Pi, as a
// performance file's mod has it: macros, routes, LFOs, envelopes, and how a TG's
// level is followed. A route, an LFO and an envelope are each one value of the
// state's ("mod.route3": a table, or false for none), so a change of one is one
// value sent and one step to undo; the Pi checks it, and says what is wrong.
//
//   matrixTab(description, state, say)   the tab's element; say(text, bad): what is wrong with what was typed
//   matrixNames(description)        the names to watch
//   routeTargets(description)       what a route can move: Map name -> { min, max,
//                      step, unit, perTg }, the names without their TG
//   routeRange(targets, route)      that of a route's target, with tg: the TG its name gives;
//                      undefined if it is none of them (a script's, or a name half typed)
//   freeRoute(state, count)         the first number with no route; 0 if there is none
//   tgText(tg), tgOf(text)          a route's TGs as they are typed: "" every one, "2",
//                      "2, 3"; tgOf throws if it is none of these
//   part(state, name, key)          one field of a table in the state, as a state of its own
//                      for a slider (key: "depth", "rates.0"), with state.js's scope's stop()

import { scope } from './state.js';
import { at, plain, put } from './util.js';
import { el } from './ui/el.js';
import { slider } from './ui/slider.js';
import { field } from './ui/field.js';

const Steps = 100;		// of a real number's depth, over its range
const NewLfo = { shape: 'sine', rate: 1 };
const NewEg = { rates: [80, 50, 50, 50], levels: [99, 70, 70, 0] };

export function routeTargets(description) {
	const out = new Map();
	for (const g of description.groups) {
		if (g.of === 'mod' && g.name !== 'macro') continue;
		for (let n = 1; n <= (g.count ?? 1); n++) {
			for (const r of g.rows) {
				if (r.fixed || r.kind === 'string') continue;
				const [min, max] = r.choices ? [0, r.choices.length - 1] : r.kind === 'bool' ? [0, 1] : [r.min, r.max];
				const depth = g.of === 'moved' && g.name === 'route';		// (its range: routeRange)
				if (!depth && (min === undefined || max === undefined)) continue;
				const perTg = g.prefix.startsWith('tg{tg}.');
				const name = g.prefix.replace('tg{tg}.', '').replace('{n}', n) + r.path;
				if (!out.has(name)) out.set(name, { min, max, step: r.kind === 'real' ? null : 1, unit: r.unit, perTg });
			}
		}
	}
	return out;
}

export function routeRange(targets, route, other = () => undefined) {
	const own = /^mod\.route(\d+)\.depth$/.exec(route.target ?? '');
	if (own) {
		const moved = other(+own[1]);
		const range = moved && !/^mod\.route/.test(moved.target ?? '') ? routeRange(targets, moved) : undefined;
		return range && { min: range.min - range.max, max: range.max - range.min, step: range.step, unit: range.unit, perTg: false, tg: undefined };
	}
	const [, tg, name] = /^(?:(?:tg(\d+)|all)\.)?(.*)$/.exec(route.target ?? '');
	const range = targets.get(name) ?? targets.get(route.target);
	return range && { ...range, tg: tg ? +tg : undefined };
}

export function freeRoute(state, count) {
	for (let n = 1; n <= count; n++) if (state.get(`mod.route${n}`) === false) return n;
	return 0;
}

export const tgText = tg => (tg === undefined || tg === null ? '' : [tg].flat().join(', '));
export function tgOf(text) {
	if (!text.trim()) return undefined;
	const list = text.split(/[\s,]+/).filter(Boolean).map(Number);
	if (!list.every(n => Number.isInteger(n) && n >= 1)) throw new Error(`"${text}" is not a TG, nor a list of them`);
	return list.length === 1 ? list[0] : list;
}

export function part(state, name, key) {
	const s = scope(state);
	return {
		get: () => at(state.get(name), key),
		set(_, v) {
			const t = plain(state.get(name) || {});
			if (at(t, key) === v) return;
			put(t, key, v);
			s.set(name, t);
		},
		begin: s.begin, end: s.end, stop: s.stop,
		watch: (_, fn) => s.watch(name, t => { if (t) fn(at(t, key)); }),
	};
}

export function matrixNames(description) {
	const names = ['mod.'];
	const macros = description.groups.find(g => g.of === 'mod' && g.name === 'macro');
	for (let n = 1; n <= (macros?.count ?? 0); n++) names.push(`macro${n}`, `macro${n}.name`);
	return names;
}

export function matrixTab(description, state, say = () => {}) {
	const { sources, shapes } = description.mod;
	const targets = routeTargets(description);
	const group = name => description.groups.find(g => g.of === 'mod' && g.name === name);

	// What there is to name: a list the browser offers as one types
	const offers = (id, names) => {
		const list = el('datalist', '', ...names.map(n => new Option('', n)));
		list.id = id;
		return list;
	};
	const lists = [offers('mod-sources', sources), offers('mod-targets', [...targets.keys()])];

	// One of a table's fields, typed: set as it is left
	function typed(p, label, { list, show = v => v ?? '', read = s => s.trim() || undefined, hint = '' } = {}) {
		const input = el('input', 'cellinput');
		input.setAttribute('aria-label', label);
		input.spellcheck = false;
		input.title = hint || label;
		if (list) input.setAttribute('list', list);
		const fill = () => { input.value = show(p.get()); };
		input.addEventListener('change', () => {
			try { p.set(null, read(input.value)); } catch (e) { say(`${e.message}.`, true); }
			fill();
		});
		input.addEventListener('keydown', e => {
			if (e.key === 'Enter') input.blur();
			else if (e.key === 'Escape') { fill(); input.blur(); }
		});
		p.watch(null, () => { if (document.activeElement !== input) fill(); });	// (not over what is being typed)
		fill();
		return input;
	}
	function channel(p) {
		const pick = el('select', 'pick');
		pick.setAttribute('aria-label', 'Channel');
		pick.title = 'The controllers and notes of this MIDI channel only';
		pick.append(new Option('any ch.', ''), ...Array.from({ length: 16 }, (_, i) => new Option(`ch. ${i + 1}`, i + 1)));
		const show = () => { pick.value = p.get() ?? ''; };
		pick.addEventListener('change', () => p.set(null, pick.value ? +pick.value : undefined));
		p.watch(null, show);
		show();
		return pick;
	}

	// The element of a table in the state, made again when what it is made of
	// (shape(table): a text) is another; make(p, table): p(key) a field of it
	function made(name, holder, shape, make) {
		let was = null, parts = [];
		const show = () => {
			const t = state.get(name);
			if (t === undefined) return;		// (not told yet)
			const now = shape(t);
			if (now === was) return;
			was = now;
			for (const p of parts) p.stop();
			parts = [];
			const p = key => { const x = part(state, name, key); parts.push(x); return x; };
			const label = holder.contains(document.activeElement) && document.activeElement.getAttribute('aria-label');
			holder.replaceChildren(...make(p, t));
			if (label) holder.querySelector(`[aria-label="${CSS.escape(label)}"]`)?.focus();	// (it stays where it was)
		};
		state.watch(name, show);
		show();
		return holder;
	}
	const bar = (p, spec) => slider({ target: null, ...spec }, p, '');

	// ---- the routes
	const routeCount = group('route')?.count ?? 0;
	const rows = el('div', 'routes');
	const head = el('div', 'route head', ...['Source', 'Scaled by', 'Target', 'TGs', 'Depth', 'Channel', ''].map(s => el('span', '', s)));
	const add = el('button', '', 'Add a route');
	const none = el('p', 'about', 'No routes. A route moves a target by what its source gives: a controller, an LFO, an envelope, a macro, how loud a TG is.');
	const other = n => state.get(`mod.route${n}`) || undefined;
	function routeRow(n) {
		const name = `mod.route${n}`;
		const row = el('div', 'route');
		row.dataset.path = name;
		made(name, row, r => (r ? JSON.stringify(routeRange(targets, r, other) ?? 'none') : ''), (p, r) => {
			row.hidden = !r;
			if (!r) return [];
			const range = routeRange(targets, r, other);
			const span = range ? range.max - range.min : 100;
			const tg = range && (!range.perTg || range.tg) ? el('span', 'cellnote', range.tg ? `TG ${range.tg}` : 'all of it')
				: typed(p('tg'), 'TGs', { show: tgText, read: tgOf, hint: 'Which TGs: 2, or 2, 3. Empty: every one' });
			const out = el('button', 'out', '×');
			out.title = 'Take this route out';
			out.setAttribute('aria-label', `Take route ${n} out`);
			out.addEventListener('click', () => state.set(name, false));
			return [
				typed(p('source'), 'Source', { list: 'mod-sources', hint: 'What moves it: a name from the list, cc74 (any CC), pad1_left_x (a game controller), or a script\'s' }),
				typed(p('by'), 'Scaled by', { list: 'mod-sources', hint: 'A second source that scales the depth: none of it at 0. Empty: the whole depth, always' }),
				typed(p('target'), 'Target', { list: 'mod-targets', hint: 'What it moves; tg2.cutoff names the TG too' }),
				tg,
				bar(p('depth'), { label: range ? `${range.min} to ${range.max}` : 'Depth', min: -span, max: span,
					step: range?.step ?? span / Steps, default: 1, unit: range?.unit,
					hint: 'How far the source, at its most, moves the target. The target\'s own range is shown on it' }),
				channel(p('channel')), out];
		});
		return row;
	}
	const all = Array.from({ length: routeCount }, (_, i) => routeRow(i + 1));
	rows.append(head, ...all);
	const counted = () => {
		const some = all.some((_, i) => state.get(`mod.route${i + 1}`));
		none.hidden = some;
		head.hidden = !some;
		add.disabled = !freeRoute(state, routeCount);
	};
	for (let n = 1; n <= routeCount; n++) state.watch(`mod.route${n}`, counted);
	counted();
	add.addEventListener('click', () => {
		const n = freeRoute(state, routeCount);
		if (!n) return;
		const target = targets.has('cutoff') ? 'cutoff' : targets.has('volume') ? 'volume' : [...targets.keys()][0];
		state.set(`mod.route${n}`, { source: sources[0], target, tg: 1, depth: 0 });
		all[n - 1].querySelector('input')?.focus();
	});

	// ---- the macros
	const macros = Array.from({ length: group('macro')?.count ?? 0 }, (_, i) => {
		const n = i + 1, [value, name] = group('macro').rows;
		return el('div', 'macro',
			field({ label: `Macro ${n}`, size: name.size }, state, `macro${n}.name`),
			slider({ label: 'Value', min: value.min, max: value.max, default: 0, target: `macro${n}` }, state, `macro${n}`));
	});

	// ---- the LFOs and the envelopes
	const on = (name, title, make) => {
		const box = el('button', 'switch');
		const show = () => {
			const t = !!state.get(name);
			box.textContent = t ? 'On' : 'Off';
			box.setAttribute('aria-pressed', t);
		};
		box.setAttribute('aria-label', `${title} on`);
		box.addEventListener('click', () => state.set(name, state.get(name) ? false : plain(make)));
		state.watch(name, show);
		show();
		return el('div', 'title', el('h2', '', title), box);
	};
	const lfo = n => {
		const name = `mod.lfo${n}`;
		const shape = t => (t ? `${'beats' in t}` : '');
		return el('section', 'group', on(name, `LFO ${n}`, NewLfo), made(name, el('div', 'items'), shape, (p, t) => {
			if (!t) return [];
			const inBeats = 'beats' in t;
			const time = el('button', 'switch', inBeats ? 'in beats' : 'in Hz');
			time.title = 'A rate of its own, or in time with the tempo';
			time.addEventListener('click', () => {
				const { rate, beats, ...rest } = state.get(name);
				state.set(name, inBeats ? { ...rest, rate: 1 } : { ...rest, beats: 4 });
			});
			return [
				bar(p('shape'), { label: 'Shape', choices: shapes, values: shapes, default: 'sine', expand: false }),
				inBeats ? bar(p('beats'), { label: 'Beats', min: 0.125, max: 64, step: 2 ** 0.25, log: true, default: 4, hint: 'A cycle takes this many beats' })
					: bar(p('rate'), { label: 'Rate', min: 0.01, max: 50, step: 1.05, log: true, unit: 'Hz', default: 1 }),
				time,
				bar(p('phase'), { label: 'Phase', min: 0, max: 1, step: 0.01, default: 0, hint: 'Where in its cycle it starts' }),
				bar(p('key_sync'), { label: 'Key sync', choices: ['off', 'on'], values: [false, true], default: false, toggle: true, hint: 'Each note starts it again' }),
				channel(p('channel'))];
		}));
	};
	const eg = n => {
		const name = `mod.eg${n}`;
		return el('section', 'group', on(name, `Envelope ${n}`, NewEg), made(name, el('div', 'items'), t => `${!!t}`, (p, t) => {
			if (!t) return [];
			const four = (key, label) => [0, 1, 2, 3].map(i =>
				bar(p(`${key}.${i}`), { label: `${label} ${i + 1}`, min: 0, max: 99, default: NewEg[key][i] }));
			return [...four('rates', 'Rate'), ...four('levels', 'Level'),
				bar(p('trigger'), { label: 'Trigger', choices: ['single', 'multi'], values: ['single', 'multi'], default: 'single',
					hint: 'single: a note starts it if no key was held; multi: every note does' }),
				channel(p('channel'))];
		}));
	};
	const several = (kind, make) => Array.from({ length: group(kind)?.count ?? 0 }, (_, i) => make(i + 1));

	const levels = group('level')?.rows ?? [];
	return el('div', 'tab matrix', ...lists,
		el('div', 'area', el('section', 'group wide', el('div', 'title', el('h2', '', 'Routes')), none, rows, add)),
		el('div', 'area', el('section', 'group wide', el('div', 'title', el('h2', '', 'Macros')), el('div', 'macros', ...macros))),
		el('div', 'area', ...several('lfo', lfo)),
		el('div', 'area', ...several('eg', eg),
			el('section', 'group', el('div', 'title', el('h2', '', 'TG levels')), el('div', 'items',
				...levels.map(r => slider({ label: r.label, min: r.min, max: r.max, step: 5, unit: r.unit, default: r.default, target: null,
					hint: 'How fast tg1_level and the others follow a TG\'s sound' }, state, `mod.${r.path}`))))));
}
