// The envelope: a DX7 EG (four rates, four levels) drawn as the engine
// runs it (egmodel.js), with a handle at the end of each segment, and the
// eight values as sliders under it.
//
//   drag a handle      up and down: its level; along: its rate (right:
//                      slower). The first few px choose which, for the
//                      drag; then it steps as a slider does. Shift: finer.
//   double-click       the handle's rate and level to their defaults
//   arrows             (a handle focused) up, down: the level; left,
//                      right: the rate (right: slower). Shift: 10.
//   the sliders        as everywhere (slider.js)
//
// Time runs left to right in log time within limits: each segment is as
// wide as the log of its time (a 1 ms attack is a sliver, 20 s a long
// slope), and its true shape is drawn within that. A handle hovered or
// dragged shows its ruler: where it would sit for 1 ms, 10 ms, 100 ms ... The key is held for a
// fixed width after segment 3; segment 4 is the release.
//
// envelope(spec, state, root) makes one, bound to root.rates.0..3 and
// root.levels.0..3. spec:
//   kind         'amp' (an operator's), 'pitch' or 'line' (a route's)
//   label        what it is called (for the handles' names)
//   rates, levels   the eight sliders' specs (label, min, max, default ...)
//   paths        { rates, levels }: the eight in the state, if they are no
//                root.rates.0 ... (then root is not given); controls: the
//                same of elements, the eight's controls, made already
//   range        a pitch envelope's range in octaves: { path, default }

import { dragged, graph, handle, shade, svgEl as make } from './graph.js';
import { slider } from './slider.js';
import { Amp, Line, Pitch, ready, segments, time } from './egmodel.js';

const Tau = 0.005;			// seconds: below this, times look alike
const MaxUnits = Math.log2(1 + 360 / Tau);	// the longest a segment takes
const Fill = 2.5;			// longest segments the width fits at once
const MinW = 20;			// px: the narrowest a segment is drawn (a handle wide)
const Held = 34;			// px: the key held, after segment 3
const Pad = { left: 10, right: 12, top: 22, bottom: 16 };
const PerPx = { level: 0.5, rate: 0.35 };	// of a step: a px of a drag (graph.js)
const Decades = ['1 ms', '10 ms', '100 ms', '1 s', '10 s', '100 s'];

const units = s => Math.log2(1 + s / Tau);

// The eight sliders' specs, from the schema's fields at prefix rates.0 ..
// levels.3 (field(path) gives one): [rates, levels]
export function sliderSpecs(field, prefix = '', hint = '') {
	return ['rates', 'levels'].map(what => [0, 1, 2, 3].map(i => {
		const f = field(`${prefix}${what}.${i}`);
		return { label: `${what[0].toUpperCase()}${i + 1}`, min: f.min, max: f.max, default: f.default,
			hint: `${f.label}${what === 'rates' ? ': higher is faster' : ''}${hint}` };
	}));
}

export function envelope(spec, state, root) {
	const kind = [Amp, Line, Pitch].find(k => k.name === spec.kind);
	const rp = i => spec.paths?.rates[i] ?? `${root}.rates.${i}`, lp = i => spec.paths?.levels[i] ?? `${root}.levels.${i}`;
	const value = (p, s) => state.get(p) ?? s.default ?? 0;
	const rates = () => [0, 1, 2, 3].map(i => value(rp(i), spec.rates[i]));
	const levels = () => [0, 1, 2, 3].map(i => value(lp(i), spec.levels[i]));

	const el = document.createElement('div');
	el.className = `eg eg-${kind.name}`;
	const { box, svg, redraw } = graph(draw, { role: 'group', label: spec.label ?? 'Envelope', sized: w => {
		const room = w - Pad.left - Pad.right - Held - 4 * MinW;
		if (!frozen) k = Math.max(0.5, room / (Fill * MaxUnits));
	} });
	const caption = document.createElement('div');
	caption.className = 'eg-caption';
	const grid = document.createElement('div');
	grid.className = 'eg-sliders';
	el.append(...ready() ? [box, caption] : [], grid);

	// the sliders: rates, then levels, a column for each segment
	const sliders = [[], []];
	for (const [row, paths, specs] of [[0, rp, spec.rates], [1, lp, spec.levels]])
		for (let i = 0; i < 4; i++) {
			const s = spec.controls ? spec.controls[row][i] : slider(specs[i], state, paths(i));
			s.addEventListener('pointerenter', () => mark(i, true));
			s.addEventListener('pointerleave', () => mark(i, false));
			sliders[row].push(s);
			grid.append(s);
		}

	// the drawing's parts, made once
	const lines = make('g', { class: 'eg-lines' }, svg);
	const ruler = make('g', { class: 'eg-ruler' }, svg);
	shade(svg);
	const area = make('path', { class: 'eg-area' }, svg);
	const held = make('path', { class: 'eg-held' }, svg);
	const curve = make('path', { class: 'eg-curve' }, svg);
	const times = make('g', { class: 'eg-times' }, svg);
	// where a note starts: silence (amp), or level 4 (pitch: the engine's
	// pitch EG starts where it ends, as the DX7's does)
	const startDot = make('circle', { class: 'eg-start', r: kind.signed ? 4 : 2.5 }, svg);
	make('title', {}, startDot).textContent = kind.signed
		? 'A note starts at level 4: the pitch EG starts where it ends' : 'A note starts from silence';
	const handles = [1, 2, 3, 4].map(n => handle(svg, n));

	let width = 0, height = 0, k = 1, frozen = false, at = null;

	let active = null;		// the handle whose ruler is shown
	function mark(i, on) {
		if (on) active = i;
		else if (active === i && !el.classList.contains('dragging')
			&& !handles[i].dataset.keyed) active = null;
		redraw();
		handles[i].classList.toggle('linked', on);
		if (i === 3 && kind.signed) startDot.classList.toggle('linked', on);
		for (const row of sliders) row[i].classList.toggle('linked', on);
	}

	// the picture: where each segment starts and ends, from the state
	function layout() {
		const segs = segments(kind, rates(), levels());
		const plotH = height - Pad.top - Pad.bottom;
		const yOf = v => Pad.top + plotH * (kind.signed ? (1 - v) / 2 : 1 - v);
		const w = segs.map(s => MinW + k * units(s.seconds));
		const x = [Pad.left];
		for (let i = 0; i < 4; i++) x.push(x[i] + w[i] + (i === 2 ? Held : 0));
		// x[i]: segment i's start (x[3]: the key's release); its end: x[i] + w[i]
		return { segs, x, w, yOf, plotH };
	}

	function draw(...size) {
		[width, height] = size;
		at = layout();
		const { segs, x, w, yOf } = at;
		const pts = [];
		segs.forEach((s, i) => {
			const sx = s.seconds > 0 ? w[i] / s.seconds : 0;
			for (const [t, v] of s.points) pts.push([x[i] + t * sx, yOf(v)]);
		});
		const d = pts.map(([px, py], n) => `${n ? 'L' : 'M'}${px.toFixed(1)},${py.toFixed(1)}`);
		// segment 3 to the key's release: held
		const hold = `M${(x[2] + w[2]).toFixed(1)},${yOf(segs[2].to).toFixed(1)}H${x[3].toFixed(1)}`;
		curve.setAttribute('d', d.slice(0, pts.length).join(''));
		held.setAttribute('d', hold + `M${x[3].toFixed(1)},${Pad.top}V${height - Pad.bottom}`);
		const base = yOf(kind.signed ? 0 : 0).toFixed(1);
		// the curve and the hold, closed down to 0 (amp) or the centre (pitch)
		const before = pts.filter(([px]) => px <= x[2] + w[2] + 0.01);
		const after = pts.filter(([px]) => px >= x[3] - 0.01);
		area.setAttribute('d',
			`M${Pad.left},${base}` + before.map(([px, py]) => `L${px.toFixed(1)},${py.toFixed(1)}`).join('')
			+ after.map(([px, py]) => `L${px.toFixed(1)},${py.toFixed(1)}`).join('')
			+ `L${pts.at(-1)[0].toFixed(1)},${base}Z`);
		startDot.setAttribute('cx', x[0]);
		startDot.setAttribute('cy', yOf(segs[0].from));

		// level lines: amp, 0 and the peak; pitch, eighths of the range (the
		// DX7's: octaves) and 0
		lines.replaceChildren();
		const levelsAt = kind.signed ? [-0.75, -0.5, -0.25, 0, 0.25, 0.5, 0.75] : [0, 1];
		for (const v of levelsAt)
			make('line', { x1: Pad.left, x2: width - Pad.right, y1: yOf(v), y2: yOf(v),
				class: v === 0 && kind.signed ? 'zero' : '' }, lines);

		// the active handle's ruler: where it would sit for 1 ms, 10 ms ...
		// from its segment's start (each segment has its own log scale)
		ruler.replaceChildren();
		if (active !== null) {
			let lastLabel = -Infinity;
			Decades.forEach((name, d) => {
				const t = 10 ** (d - 3);
				for (const m of k * Math.log2(10) >= 40 ? [1, 2, 5] : [1]) {	// (2 and 5: if there is room)
					const rx = x[active] + MinW + k * units(t * m);
					if (rx > width - Pad.right) break;
					make('line', { x1: rx, x2: rx, y1: Pad.top - 6, y2: height - Pad.bottom,
						class: m === 1 ? 'major' : 'minor' }, ruler);
					if (m === 1 && rx - lastLabel >= 30) {
						make('text', { x: rx, y: Pad.top - 11, 'text-anchor': 'middle' }, ruler).textContent = name;
						lastLabel = rx;
					}
				}
			});
			make('line', { x1: x[active], x2: x[active], y1: Pad.top - 6, y2: height - Pad.bottom,
				class: 'origin' }, ruler);
		}

		// each segment's time, under it if there is room
		times.replaceChildren();
		segs.forEach((s, i) => {
			if (w[i] < 34) return;
			const t = make('text', { x: x[i] + w[i] / 2, y: height - 4, 'text-anchor': 'middle' }, times);
			t.textContent = time(s.seconds);
		});

		const r = rates(), l = levels();
		handles.forEach((h, i) => {
			const hx = x[i] + w[i], hy = yOf(segs[i].to);
			h.setAttribute('transform', `translate(${hx.toFixed(1)},${hy.toFixed(1)})`);
			const name = `${spec.label ? spec.label + ' ' : ''}point ${i + 1}`;
			h.setAttribute('aria-label', name);
			h.setAttribute('aria-valuetext', `rate ${r[i]}, level ${l[i]}, ${time(segs[i].seconds)}`);
			h.querySelector('title').textContent =
				`${i + 1}: rate ${r[i]}, level ${l[i]}` + (kind.signed ? ` (${semis(segs[i].to)})` : '')
				+ ` · ${time(segs[i].seconds)}`;
		});

		const attack = segs[0].seconds + segs[1].seconds + segs[2].seconds;
		caption.textContent = `to the hold ${time(attack)} · release ${time(segs[3].seconds)}`
			+ (kind.signed ? ` · held at ${semis(segs[2].to)}` : '');
	}
	const semis = y => {
		const s = Pitch.semitones(y, value(spec.range.path, spec.range));
		return `${s >= 0 ? '+' : '−'}${Math.abs(s).toFixed(Math.abs(s) < 10 ? 1 : 0)} st`;
	};

	for (let i = 0; i < 4; i++) { state.watch(rp(i), redraw); state.watch(lp(i), redraw); }
	if (spec.range) state.watch(spec.range.path, redraw);

	handles.forEach((h, i) => {
		const knob = (path, f, value, per) => ({ path, min: f.min ?? 0, max: f.max ?? 99, value, per });
		const drag = dragged(h, { state, box: el, label: `${spec.label ?? 'EG'} point ${i + 1}`,
			up: knob(lp(i), spec.levels[i], () => levels()[i], PerPx.level), along: knob(rp(i), spec.rates[i], () => rates()[i], -PerPx.rate),
			defaults: [[rp(i), spec.rates[i].default], [lp(i), spec.levels[i].default]],
			ended: () => { frozen = false; mark(i, false); },
			// (moved by keys, it shows its ruler until it loses the focus)
			keyed: () => { if (!h.dataset.keyed) { h.dataset.keyed = 1; mark(i, true); } } });
		h.addEventListener('pointerdown', () => { frozen = drag.now; });	// (the scale stays, for the drag)
		h.addEventListener('pointerenter', () => mark(i, true));
		h.addEventListener('pointerleave', () => { if (!drag.now) mark(i, false); });
		h.addEventListener('blur', () => { delete h.dataset.keyed; mark(i, false); });
	});

	return el;
}
