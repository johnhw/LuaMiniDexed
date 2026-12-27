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
//                      control: its control (an element) }

import { el } from './el.js';
import { dragged, graph, handle, shade, svgEl } from './graph.js';

const Pad = { left: 12, right: 12, top: 18, bottom: 16 };
const Held = 0.16, Least = 0.05;	// of the width: the key held; and a stage of no length (its handle needs some)
const PerPx = 1 / 200;			// a px of a drag: this much of the range (finer than the drawing)

export function adsr({ label = 'Envelope', stages }, state) {
	const value = i => state.get(stages[i].path) ?? stages[i].default ?? stages[i].min;
	const part = i => (value(i) - stages[i].min) / (stages[i].max - stages[i].min);
	const { box, svg, redraw } = graph(draw, { role: 'group', label });
	const whole = el('div', 'eg eg-adsr', box, el('div', 'eg-sliders', ...stages.map(s => s.control)));
	const lines = svgEl('g', { class: 'eg-lines' }, svg);
	shade(svg);
	const [area, held, curve] = ['area', 'held', 'curve'].map(c => svgEl('path', { class: `eg-${c}` }, svg));
	const handles = ['A', 'D', 'S', 'R'].map(letter => handle(svg, letter));

	function draw(width, height) {
		const room = width - Pad.left - Pad.right, base = height - Pad.bottom;
		const long = i => room * (Least + (1 - Held - 3 * Least) / 3 * part(i));
		const x = [Pad.left];
		for (const w of [long(0), long(1), room * Held, long(3)]) x.push(x.at(-1) + w);
		const s = Pad.top + (base - Pad.top) * (1 - part(2));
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
		lines.replaceChildren(...[Pad.top, base].map(y => svgEl('line', { x1: Pad.left, x2: width - Pad.right, y1: y, y2: y })));
		[Pad.top, s, s, base].forEach((y, i) => {
			const h = handles[i], text = `${stages[i].label}: ${value(i)}`;
			h.setAttribute('transform', `translate(${x[i + 1].toFixed(1)},${y.toFixed(1)})`);
			for (const [k, v] of Object.entries({ 'aria-label': `${label} ${stages[i].label}`, 'aria-valuenow': value(i),
				'aria-valuemin': stages[i].min, 'aria-valuemax': stages[i].max })) h.setAttribute(k, v);
			h.querySelector('title').textContent = i === 1 ? `${text}, ${stages[2].label}: ${value(2)}` : text;
		});
	}
	for (const s of stages) state.watch(s.path, redraw);

	const knobs = stages.map((s, i) => ({ ...s, value: () => value(i), per: (s.max - s.min) * PerPx }));
	handles.forEach((h, i) => {
		const mark = on => { for (const e of [h, stages[i].control]) e.classList.toggle('linked', on); };
		const drag = dragged(h, { state, box: whole, label: `${label} ${stages[i].label}`, along: i === 2 ? undefined : knobs[i], up: i === 1 || i === 2 ? knobs[2] : undefined,
			defaults: [[stages[i].path, stages[i].default]], ended: () => mark(false) });
		for (const e of [h, stages[i].control]) {
			e.addEventListener('pointerenter', () => mark(true));
			e.addEventListener('pointerleave', () => { if (!drag.now) mark(false); });
		}
	});
	return whole;
}
