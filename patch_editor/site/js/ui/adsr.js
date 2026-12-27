// The envelope of a described synth (panel.js): attack, decay, sustain and release drawn, with a handle for each,
// and their four controls under the drawing. How long each lasts is the synth's own to know, so the drawing has
// no times: a stage is as wide as its value, and the sustain as high.
//
//   drag a handle      along: its stage; D also up and down: the sustain, which is S's (the first few px choose
//                      which). Shift: finer
//   double-click       the default
//   arrows             (a handle focused) as a drag, a step; Shift: 10
//
//   adsr({ label, stages }, state) -> element     stages, in that order: { path, label, min, max, default, step,
//                      control: its control (an element) }. The look is css/envelope.css's

import { endRun } from './slider.js';
import { clamp, coalesce } from '../util.js';

const Svg = 'http://www.w3.org/2000/svg';
const Pad = { left: 12, right: 12, top: 18, bottom: 16 };
const Held = 0.16, Least = 0.05;	// of the width: the key held; and a stage of no length (its handle needs some)
const Lock = 5, Fine = 0.25;		// (envelope.js's)
const PerPx = 1 / 200;			// a px of a drag: this much of the range (finer than the drawing, as envelope.js's)
const Letters = ['A', 'D', 'S', 'R'];

const make = (tag, attrs = {}, parent) => {
	const e = document.createElementNS(Svg, tag);
	for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
	if (parent) parent.append(e);
	return e;
};
let shades = 0;

export function adsr({ label = 'Envelope', stages }, state) {
	const div = (cls, ...content) => {
		const e = document.createElement('div');
		e.className = cls;
		e.append(...content);
		return e;
	};
	const value = i => state.get(stages[i].path) ?? stages[i].default ?? stages[i].min;
	const part = i => (value(i) - stages[i].min) / (stages[i].max - stages[i].min);
	const graph = div('eg-graph'), el = div('eg eg-adsr', graph, div('eg-sliders', ...stages.map(s => s.control)));
	const svg = make('svg', { role: 'group', 'aria-label': label }, graph);
	const shadeId = `adsr-shade-${++shades}`;	// (as envelope.js's: the theme's colours)
	const lines = make('g', { class: 'eg-lines' }, svg);
	const shade = make('linearGradient', { id: shadeId, x1: 0, y1: 0, x2: 0, y2: 1 }, make('defs', {}, svg));
	make('stop', { class: 'eg-shade-top', offset: 0 }, shade);
	make('stop', { class: 'eg-shade-bottom', offset: 1 }, shade);
	svg.style.setProperty('--eg-shade', `url(#${shadeId})`);
	const area = make('path', { class: 'eg-area' }, svg), held = make('path', { class: 'eg-held' }, svg);
	const curve = make('path', { class: 'eg-curve' }, svg);
	const handles = Letters.map(letter => {
		const g = make('g', { class: 'eg-handle', tabindex: 0, role: 'slider' }, svg);
		make('circle', { r: 8 }, g);
		make('text', { 'text-anchor': 'middle', dy: '0.35em' }, g).textContent = letter;
		make('title', {}, g);
		return g;
	});
	let width = 0, height = 0;

	// what a stage's whole range takes of the width, and the sustain's of the height
	const along = () => (width - Pad.left - Pad.right) * (1 - Held - 3 * Least) / 3;
	const down = () => height - Pad.top - Pad.bottom;
	function draw() {
		if (!width) return;
		const least = (width - Pad.left - Pad.right) * Least, base = height - Pad.bottom;
		const x = [Pad.left];
		x.push(x[0] + least + along() * part(0));
		x.push(x[1] + least + along() * part(1));
		x.push(x[2] + (width - Pad.left - Pad.right) * Held);
		x.push(x[3] + least + along() * part(3));
		const s = Pad.top + down() * (1 - part(2));
		// (a fall as a sound falls: fast, then slower)
		const fall = (x0, y0, x1, y1) => Array.from({ length: 16 }, (_, i) => {
			const t = (i + 1) / 16, y = y1 + (y0 - y1) * (Math.exp(-4 * t) - Math.exp(-4)) / (1 - Math.exp(-4));
			return `L${(x0 + (x1 - x0) * t).toFixed(1)},${y.toFixed(1)}`;
		}).join('');
		const rise = `M${x[0]},${base}L${x[1].toFixed(1)},${Pad.top}${fall(x[1], Pad.top, x[2], s)}`;
		const end = fall(x[3], s, x[4], base);
		curve.setAttribute('d', `${rise}M${x[3].toFixed(1)},${s.toFixed(1)}${end}`);
		held.setAttribute('d', `M${x[2].toFixed(1)},${s.toFixed(1)}H${x[3].toFixed(1)}M${x[3].toFixed(1)},${Pad.top}V${base}`);
		area.setAttribute('d', `${rise}H${x[3].toFixed(1)}${end}Z`);
		lines.replaceChildren(...[Pad.top, base].map(y => make('line', { x1: Pad.left, x2: width - Pad.right, y1: y, y2: y })));
		[[x[1], Pad.top], [x[2], s], [x[3], s], [x[4], base]].forEach(([hx, hy], i) => {
			const h = handles[i], text = `${stages[i].label}: ${value(i)}`;
			h.setAttribute('transform', `translate(${hx.toFixed(1)},${hy.toFixed(1)})`);
			for (const [k, v] of Object.entries({ 'aria-label': `${label} ${stages[i].label}`, 'aria-valuenow': value(i),
				'aria-valuemin': stages[i].min, 'aria-valuemax': stages[i].max })) h.setAttribute(k, v);
			h.querySelector('title').textContent = i === 1 ? `${text}, ${stages[2].label}: ${value(2)}` : text;
		});
	}
	const redraw = coalesce(draw, requestAnimationFrame);
	for (const s of stages) state.watch(s.path, redraw);
	new ResizeObserver(() => {
		width = svg.clientWidth;
		height = svg.clientHeight;
		svg.setAttribute('viewBox', `0 0 ${width} ${height}`);
		draw();
	}).observe(svg);

	const put = (i, v) => {
		const { min, max, step = 1, path } = stages[i];
		state.set(path, clamp(+(min + Math.round((v - min) / step) * step).toFixed(6), min, max));
	};
	const mark = (i, on) => {
		handles[i].classList.toggle('linked', on);
		stages[i].control.classList.toggle('linked', on);
	};
	handles.forEach((h, i) => {
		stages[i].control.addEventListener('pointerenter', () => mark(i, true));
		stages[i].control.addEventListener('pointerleave', () => mark(i, false));
		h.addEventListener('pointerenter', () => mark(i, true));
		h.addEventListener('pointerleave', () => { if (!drag) mark(i, false); });
		let drag = null;	// { of: the stage it changes, once that is known; v: its value, not rounded }
		h.addEventListener('pointerdown', e => {
			if (e.button !== 0) return;
			e.preventDefault();
			h.focus();
			endRun();
			h.setPointerCapture(e.pointerId);
			drag = { of: i === 1 ? null : i, v: value(i), tx: 0, ty: 0, x: e.clientX, y: e.clientY };
			state.begin(`${label} ${stages[i].label}`);
			el.classList.add('dragging');
		});
		h.addEventListener('pointermove', e => {
			if (!drag) return;
			let dx = e.clientX - drag.x, dy = e.clientY - drag.y;
			[drag.x, drag.y] = [e.clientX, e.clientY];
			if (drag.of === null) {
				drag.tx += dx;
				drag.ty += dy;
				if (Math.hypot(drag.tx, drag.ty) < Lock) return;
				drag.of = Math.abs(drag.ty) > Math.abs(drag.tx) ? 2 : 1;
				drag.v = value(drag.of);
				[dx, dy] = [drag.tx, drag.ty];
			}
			el.classList.add(drag.of === 2 ? 'dragging-level' : 'dragging-rate');
			const { min, max } = stages[drag.of];
			const moved = (drag.of === 2 ? -dy : dx) * PerPx * (e.shiftKey ? Fine : 1);
			drag.v = clamp(drag.v + moved * (max - min), min, max);
			put(drag.of, drag.v);
		});
		const stop = () => {
			if (!drag) return;
			drag = null;
			state.end();
			el.classList.remove('dragging', 'dragging-level', 'dragging-rate');
			mark(i, false);
		};
		h.addEventListener('pointerup', stop);
		h.addEventListener('pointercancel', stop);
		h.addEventListener('dblclick', () => { endRun(); state.set(stages[i].path, stages[i].default); });
		h.addEventListener('keydown', e => {
			const to = { ArrowRight: [i, 1], ArrowLeft: [i, -1], ArrowUp: [i === 1 ? 2 : i, 1], ArrowDown: [i === 1 ? 2 : i, -1] }[e.key];
			if (!to) return;
			e.preventDefault();
			endRun();
			put(to[0], value(to[0]) + to[1] * (e.shiftKey ? 10 : 1) * (stages[to[0]].step ?? 1));
		});
	});
	return el;
}
