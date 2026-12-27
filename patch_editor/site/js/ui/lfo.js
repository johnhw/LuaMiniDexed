// The drawing of an LFO of a described synth (panel.js), over its controls: two cycles of its shape, coming in if it
// has a fade. The live page has it too.
//
//   lfoDrawing({ label, shape, fade }, state) -> element     shape, fade: { path, default }, fade with its min and max; or
//                      undefined. The look is css/envelope.css's

import { coalesce } from '../util.js';

const Svg = 'http://www.w3.org/2000/svg', Cycles = 2, Points = 128, Pad = 10;
// (by the names that src/lua/notemod.lua has; one that is not known is drawn as a line)
const Steps = [0.3, -0.7, 0.9, -0.2, 0.6, -1, 0.1, 0.8, -0.5];		// (for what is by chance)
const smooth = t => t * t * (3 - 2 * t);
const Shapes = {
	sine: x => Math.sin(2 * Math.PI * x),
	triangle: x => { const t = (x + 0.25) % 1; return t < 0.5 ? 4 * t - 1 : 3 - 4 * t; },
	saw: x => 1 - 2 * (x % 1),
	square: x => (x % 1 < 0.5 ? 1 : -1),
	random: x => Steps[Math.floor(4 * x) % Steps.length],
	smooth: x => { const i = Math.floor(4 * x), a = Steps[i % Steps.length], b = Steps[(i + 1) % Steps.length]; return a + (b - a) * smooth(4 * x - i); },
};

export function lfoDrawing({ label = 'LFO', shape, fade }, state) {
	const make = (tag, attrs, parent) => {
		const e = document.createElementNS(Svg, tag);
		for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
		parent?.append(e);
		return e;
	};
	const el = document.createElement('div');
	el.className = 'eg-graph lfo-graph';
	const svg = make('svg', { role: 'img' });
	el.append(svg);
	const zero = make('line', {}, make('g', { class: 'eg-lines' }, svg)), curve = make('path', { class: 'eg-curve' }, svg);
	zero.setAttribute('class', 'zero');
	const value = f => f && (state.get(f.path) ?? f.default);
	const draw = () => {
		const w = svg.clientWidth, h = svg.clientHeight;
		if (!w) return;
		svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
		const name = value(shape), of = Shapes[name] ?? (() => 0);
		const slow = fade ? (value(fade) - fade.min) / (fade.max - fade.min) : 0;	// (the part of the drawing that it takes to come in)
		for (const [k, v] of Object.entries({ x1: Pad, x2: w - Pad, y1: h / 2, y2: h / 2 })) zero.setAttribute(k, v);
		curve.setAttribute('d', Array.from({ length: Points + 1 }, (_, i) => {
			const t = i / Points, y = of(Cycles * t * 0.9999) * (slow > 0 ? Math.min(1, t / slow) : 1);
			return `${i ? 'L' : 'M'}${(Pad + t * (w - 2 * Pad)).toFixed(1)},${(h / 2 - y * (h / 2 - Pad)).toFixed(1)}`;
		}).join(''));
		svg.setAttribute('aria-label', `${label}: ${name}`);
	};
	const redraw = coalesce(draw, requestAnimationFrame);
	for (const f of [shape, fade]) if (f) state.watch(f.path, redraw);
	new ResizeObserver(redraw).observe(svg);
	return el;
}
