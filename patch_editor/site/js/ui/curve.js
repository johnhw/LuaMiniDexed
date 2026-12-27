// A filter's curve, as a synth's own code has it (editor/code.js, its drawings): how loud each frequency comes through.
// It is the synth's to be honest: a test holds it to what the engine does.
//
//   drawing({ paths, curve }, state) -> element     paths: the state's that it follows; curve(): { db (Hz), text }: how
//                      loud a frequency is, in dB (none: nothing comes through), and what is said under it

import { el } from './el.js';
import { graph, svgEl } from './graph.js';

const Pad = 10, Points = 160;
const Lowest = 30, Highest = 18000, Loud = 18, Soft = -36;		// Hz, dB: what is drawn
let curves = 0;

export function drawing({ paths, curve }, state) {
	const { box, svg, redraw } = graph(draw, { label: 'The filter' }), caption = el('div', 'eg-caption');
	const lines = svgEl('g', { class: 'eg-lines' }, svg), names = svgEl('g', { class: 'eg-times' }, svg);
	const id = `curve-${++curves}`, frame = svgEl('rect', {}, svgEl('clipPath', { id }, svg)), within = svgEl('g', { 'clip-path': `url(#${id})` }, svg);
	const area = svgEl('path', { class: 'eg-area', style: 'fill: var(--eg-area)' }, within), line = svgEl('path', { class: 'eg-curve' }, within);
	function draw(w, h) {
		const base = h - 14, x = hz => Pad + (w - 2 * Pad) * Math.log(hz / Lowest) / Math.log(Highest / Lowest);
		const y = db => Pad / 2 + (base - Pad / 2) * (Loud - Math.max(2 * Soft, db)) / (Loud - Soft);
		for (const [k, v] of Object.entries({ x: Pad, y: 0, width: w - 2 * Pad, height: base })) frame.setAttribute(k, v);
		lines.replaceChildren(svgEl('line', { x1: Pad, x2: w - Pad, y1: y(0), y2: y(0) }), ...[100, 1000, 10000].map(f => svgEl('line', { x1: x(f), x2: x(f), y1: Pad / 2, y2: base })));
		names.replaceChildren(...[[100, '100'], [1000, '1 kHz'], [10000, '10']].map(([f, text]) => {
			const t = svgEl('text', { x: x(f), y: h - 3, 'text-anchor': 'middle' });
			t.textContent = text;
			return t;
		}));
		const { db, text } = curve();
		const d = !db ? '' : Array.from({ length: Points + 1 }, (_, i) => {
			const f = Lowest * (Highest / Lowest) ** (i / Points);
			return `${i ? 'L' : 'M'}${x(f).toFixed(1)},${y(db(f)).toFixed(1)}`;
		}).join('');
		line.setAttribute('d', d);
		area.setAttribute('d', d && `${d}L${x(Highest).toFixed(1)},${base}L${x(Lowest).toFixed(1)},${base}Z`);
		caption.textContent = text;
	}
	for (const p of paths) state.watch(p, redraw);
	return el('div', 'eg', box, caption);
}
