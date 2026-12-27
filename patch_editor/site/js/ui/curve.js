// A curve of a synth's own, as its editor/code.js works it out (its drawings): how loud each frequency comes through a
// filter. It is the synth's to be honest: a test holds it to what the engine does.
//
//   drawing({ paths, curve }, state) -> element     paths: the state's that it follows; curve(): { points: [[Hz, dB], ...],
//                      text } (text: under it). The look is css/envelope.css's

import { coalesce } from '../util.js';

const Svg = 'http://www.w3.org/2000/svg', Pad = 10;
export const Lowest = 30, Highest = 18000, Loud = 18, Soft = -36;		// Hz, dB: what is drawn

let curves = 0;

export function drawing({ paths, curve }, state) {
	const make = (tag, attrs, parent) => {
		const e = document.createElementNS(Svg, tag);
		for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
		parent?.append(e);
		return e;
	};
	const el = document.createElement('div'), graph = document.createElement('div'), caption = document.createElement('div');
	el.className = 'eg';
	graph.className = 'eg-graph';
	caption.className = 'eg-caption';
	const svg = make('svg', { role: 'img', 'aria-label': 'The filter' });
	graph.append(svg);
	el.append(graph, caption);
	const lines = make('g', { class: 'eg-lines' }, svg), names = make('g', { class: 'eg-times' }, svg);
	const id = `curve-${++curves}`, frame = make('rect', {}, make('clipPath', { id }, svg)), within = make('g', { 'clip-path': `url(#${id})` }, svg);
	const area = make('path', { class: 'eg-area', style: 'fill: var(--eg-area)' }, within), line = make('path', { class: 'eg-curve' }, within);
	const draw = () => {
		const w = svg.clientWidth, h = svg.clientHeight;
		if (!w) return;
		svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
		const base = h - 14, x = hz => Pad + (w - 2 * Pad) * Math.log(hz / Lowest) / Math.log(Highest / Lowest);
		const y = db => Pad / 2 + (base - Pad / 2) * (Loud - Math.max(2 * Soft, db)) / (Loud - Soft);
		for (const [k, v] of Object.entries({ x: Pad, y: 0, width: w - 2 * Pad, height: base })) frame.setAttribute(k, v);
		lines.replaceChildren(make('line', { x1: Pad, x2: w - Pad, y1: y(0), y2: y(0) }), ...[100, 1000, 10000].map(f => make('line', { x1: x(f), x2: x(f), y1: Pad / 2, y2: base })));
		names.replaceChildren(...[[100, '100'], [1000, '1 kHz'], [10000, '10']].map(([f, text]) => {
			const t = make('text', { x: x(f), y: h - 3, 'text-anchor': 'middle' });
			t.textContent = text;
			return t;
		}));
		const { points, text } = curve();
		const d = points.map(([f, db], i) => `${i ? 'L' : 'M'}${x(f).toFixed(1)},${y(db).toFixed(1)}`).join('');
		line.setAttribute('d', d);
		area.setAttribute('d', d && `${d}L${x(points.at(-1)[0]).toFixed(1)},${base}L${x(points[0][0]).toFixed(1)},${base}Z`);
		caption.textContent = text ?? '';
	};
	const redraw = coalesce(draw, requestAnimationFrame);
	for (const p of paths) state.watch(p, redraw);
	new ResizeObserver(redraw).observe(svg);
	return el;
}
