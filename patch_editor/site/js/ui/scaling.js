// The drawing of a DX7's scaling by the key, of a described synth that has it (src/audio/dx7notes.h), over its controls:
// how loud each key is, by the engine's own sum (egmodel.js), with the break point as a line across it.
//
//   Rows               the names of its rows, in the engine's order: how a panel knows it
//   scalingDrawing({ label, rows }, state) -> element     rows: those, each { path, default, choices }

import { ready, scaling } from './egmodel.js';
import { graph, svgEl } from './graph.js';

export const Rows = ['output_level', 'breakpoint', 'left_depth', 'right_depth', 'left_curve', 'right_curve'];
const Pad = 10, Soft = -48;				// px; dB: the least that is drawn
const Low = 21, High = 108, Breakpoint = 21;		// keys: a piano's; and the break point's 0

export function scalingDrawing({ label = 'Level by key', rows }, state) {
	const value = r => state.get(r.path) ?? r.default;
	const number = r => (r.choices ? Math.max(0, r.choices.indexOf(value(r))) : value(r));
	if (!ready()) return document.createElement('div');	// (the live page: its controls alone)
	const { box, svg, redraw } = graph(draw, { className: 'scaling-graph' });
	const lines = svgEl('g', { class: 'eg-lines' }, svg), names = svgEl('g', { class: 'eg-times' }, svg);
	const area = svgEl('path', { class: 'eg-area' }, svg), at = svgEl('path', { class: 'eg-held' }, svg), curve = svgEl('path', { class: 'eg-curve' }, svg);
	function draw(w, h) {
		const base = h - 14, x = key => Pad + (w - 2 * Pad) * (key - Low) / (High - Low), y = db => Pad + (base - Pad) * Math.max(Soft, db) / Soft;
		const dB = scaling(rows.map(number));
		const d = Array.from({ length: High - Low + 1 }, (_, i) => `${i ? 'L' : 'M'}${x(Low + i).toFixed(1)},${y(dB[Low + i]).toFixed(1)}`).join('');
		curve.setAttribute('d', d);
		area.setAttribute('d', `${d}L${x(High).toFixed(1)},${base}L${x(Low).toFixed(1)},${base}Z`);
		const point = Math.max(Low, Math.min(High, number(rows[1]) + Breakpoint));
		at.setAttribute('d', `M${x(point).toFixed(1)},${Pad / 2}V${base}`);
		lines.replaceChildren(...[0, -24, Soft].map(db => svgEl('line', { x1: Pad, x2: w - Pad, y1: y(db), y2: y(db) })));
		names.replaceChildren(...[1, 2, 3, 4, 5].map(octave => {
			const t = svgEl('text', { x: x(24 + 12 * octave), y: h - 3, 'text-anchor': 'middle' });
			t.textContent = `C${octave}`;
			return t;
		}));
		svg.setAttribute('aria-label', `${label}: ${dB[Low].toFixed(0)} dB at the lowest key, ${dB[High].toFixed(0)} dB at the highest`);
	}
	for (const r of rows) state.watch(r.path, redraw);
	return box;
}
