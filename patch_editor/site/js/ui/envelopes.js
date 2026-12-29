// The forms of envelope that a described synth may have, each known by the names of its rows, and its drawing. Another
// form is a line here and its drawing: whoever makes a panel of rows (panel.js, render.js, live.js) goes by this.
//
//   Forms[name] = { rows: [their names in a group], with: [others by which it is known], short: [what each control is
//                      called under the drawing, if not by its label], draw: fn ({ label, stages }, state) }   (adsr.js says of these)
//   formOf(has)     the name of the first form of which has(row name) is true of every row; undefined: none

import { adsr } from './adsr.js';
import { envelope } from './rateslevels.js';

// (a DX7's: src/audio/dx7notes.h)
const Stages = [1, 2, 3, 4], Eight = ['rate', 'level'].flatMap(what => Stages.map(n => what + n)), Short = ['R', 'L'].flatMap(c => Stages.map(n => c + n));
const two = list => ({ rates: list.slice(0, 4), levels: list.slice(4, 8) });
function ratesLevels(kind) {
	return ({ label, stages }, state) => {
		const { rates, levels } = two(stages), range = stages[8];
		const el = envelope({ kind, label, rates, levels, range, paths: two(stages.map(s => s.path)), controls: [rates, levels].map(l => l.map(s => s.control)) }, state);
		if (range) el.append(range.control);
		return el;
	};
}

export const Forms = {
	adsr: { rows: ['attack', 'decay', 'sustain', 'release'], draw: adsr },
	pitch: { rows: [...Eight, 'range'], short: Short, draw: ratesLevels('pitch') },
	amp: { rows: Eight, with: ['output_level'], short: Short, draw: ratesLevels('amp') },
	line: { rows: Eight, short: Short, draw: ratesLevels('line') },
};
export const formOf = has => Object.keys(Forms).find(name => [...Forms[name].rows, ...Forms[name].with ?? []].every(has));
