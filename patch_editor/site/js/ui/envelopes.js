// The forms of envelope that a described synth may have, each known by the names of its rows, and its drawing. Another
// form is a line here and its drawing: whoever makes a panel of rows (panel.js, render.js, live.js) goes by this.
//
//   Forms[name] = { rows: [their names in a group], draw: fn ({ label, stages }, state) }   (adsr.js says of these)
//   formOf(has)     the name of the first form of which has(row name) is true of every row; undefined: none

import { adsr } from './adsr.js';

export const Forms = {
	adsr: { rows: ['attack', 'decay', 'sustain', 'release'], draw: adsr },
};
export const formOf = has => Object.keys(Forms).find(name => Forms[name].rows.every(has));
