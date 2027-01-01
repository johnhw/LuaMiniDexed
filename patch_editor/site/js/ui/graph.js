// What the drawings share (the envelopes', an LFO's, a filter's curve, the algorithm's): an SVG that is drawn again as
// what it shows changes, and handles that are dragged. The look is css/envelope.css's.
//
//   svgEl(tag, attrs, parent)     an SVG element made
//   graph(draw, { role, label, className, sized }) -> { box, svg, redraw }     draw(width, height), at its size and
//                      as redraw() asks, once a frame; sized(width): before the first and as the width is another
//   shade(svg)         the area's shade, whose colours are the theme's: a theme has it as fill: var(--eg-shade)
//   handle(svg, text)  one, round, with text on it: a <title> in it is its tooltip
//   dragged(h, { state, box, label, along, up, defaults, ended, keyed })     a handle moves values:
//     along, up        what a drag that way moves, one or both: { path, value(), min, max, step, per: how much of it a px
//                      is, below 0: the other way }. With both the first few px choose which, for the drag. Shift: finer
//     arrows           a step of it, with Shift 10 (one alone: by either pair)
//     defaults         by a double click: what they are set to, [[path, value], ...]
//     label            of the step to undo; box: the element that shows a drag (its class); ended(), keyed(): after

import { endRun } from './slider.js';
import { clamp, coalesce } from '../util.js';

const Svg = 'http://www.w3.org/2000/svg';
const Lock = 5, Fine = 0.25;		// px; and a px with Shift, of one without
let shades = 0;

export function svgEl(tag, attrs = {}, parent) {
	const e = document.createElementNS(Svg, tag);
	for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
	parent?.append(e);
	return e;
}

export function graph(draw, { role = 'img', label = '', className = '', sized = () => {} } = {}) {
	const box = document.createElement('div');
	box.className = `eg-graph ${className}`.trim();
	const svg = svgEl('svg', { role, 'aria-label': label }, box);
	let width = 0, height = 0;
	const drawn = () => { if (width) draw(width, height); };
	new ResizeObserver(() => {
		[width, height] = [svg.clientWidth, svg.clientHeight];
		svg.setAttribute('viewBox', `0 0 ${width} ${height}`);
		sized(width);
		drawn();
	}).observe(svg);
	return { box, svg, redraw: coalesce(drawn, requestAnimationFrame) };
}

export function shade(svg) {
	const id = `eg-shade-${++shades}`, g = svgEl('linearGradient', { id, x1: 0, y1: 0, x2: 0, y2: 1 }, svgEl('defs', {}, svg));
	svgEl('stop', { class: 'eg-shade-top', offset: 0 }, g);
	svgEl('stop', { class: 'eg-shade-bottom', offset: 1 }, g);
	svg.style.setProperty('--eg-shade', `url(#${id})`);
}

export function handle(svg, text) {
	const g = svgEl('g', { class: 'eg-handle', tabindex: 0, role: 'slider' }, svg);
	svgEl('circle', { r: 8 }, g);
	svgEl('text', { 'text-anchor': 'middle', dy: '0.35em' }, g).textContent = text;
	svgEl('title', {}, g);
	return g;
}

export function dragged(h, { state, box, label, along, up, defaults, ended = () => {}, keyed = () => {} }) {
	const set = (k, v) => {
		const { min, max, step = 1 } = k;
		state.set(k.path, clamp(+(min + Math.round((v - min) / step) * step).toFixed(6), min, max));
	};
	let drag = null;	// { of: what it moves, once that is known; v: its value, not rounded }
	h.addEventListener('pointerdown', e => {
		if (drag || e.button !== 0) return;	// (nor for a second finger: the first one's step would stay open)
		e.preventDefault();
		h.focus();
		endRun();
		h.setPointerCapture(e.pointerId);
		drag = { by: e.pointerId, of: null, v: 0, tx: 0, ty: 0, x: e.clientX, y: e.clientY };
		state.begin(label);
		box.classList.add('dragging');
	});
	h.addEventListener('pointermove', e => {
		if (e.pointerId !== drag?.by) return;
		let dx = e.clientX - drag.x, dy = e.clientY - drag.y;
		[drag.x, drag.y] = [e.clientX, e.clientY];
		if (!drag.of) {
			drag.tx += dx;
			drag.ty += dy;
			if (along && up && Math.hypot(drag.tx, drag.ty) < Lock) return;
			drag.of = !along || (up && Math.abs(drag.ty) >= Math.abs(drag.tx)) ? up : along;
			drag.v = drag.of.value();
			box.classList.add(drag.of === up ? 'dragging-level' : 'dragging-rate');
			[dx, dy] = [drag.tx, drag.ty];
		}
		const { min, max, per } = drag.of;
		drag.v = clamp(drag.v + (drag.of === up ? -dy : dx) * per * (e.shiftKey ? Fine : 1), min, max);
		set(drag.of, drag.v);
	});
	const stop = e => {
		if (e.pointerId !== drag?.by) return;
		drag = null;
		state.end();
		box.classList.remove('dragging', 'dragging-level', 'dragging-rate');
		ended();
	};
	h.addEventListener('pointerup', stop);
	h.addEventListener('pointercancel', stop);
	h.addEventListener('dblclick', () => {
		endRun();
		state.begin(`${label}: default`);
		for (const [path, v] of defaults) state.set(path, v);
		state.end();
	});
	h.addEventListener('keydown', e => {
		const [k, way] = { ArrowUp: [up ?? along, 1], ArrowDown: [up ?? along, -1], ArrowRight: [along ?? up, 1], ArrowLeft: [along ?? up, -1] }[e.key] ?? [];
		if (!k) return;
		e.preventDefault();
		endRun();
		set(k, k.value() + way * Math.sign(k.per) * (e.shiftKey ? 10 : 1) * (k.step ?? 1));
		keyed();
	});
	return { get now() { return !!drag; } };
}
