// What a synth's panel draws by the shape of its rows: an envelope, an LFO, the routes. panel.js finds them (arrange); the
// editor's page (render.js) and the live page draw them by this.
//
// An item of a card is a reference to a row (the row itself, or its path: whoever has the item knows), or one of
//   { form, stages: [ref, ...], label }     the rows of a form of envelope (envelopes.js), drawn over their controls
//   { lfo: { shape, fade }, label }         drawn over its rows, which are items too; fade: perhaps none
//   { scaling: { its rows }, label }        the same: a level by the key (scaling.js)
//   { routes: [{ source, by, target, depth }, ...], label }     a line for each; by: perhaps none
//
//   mapRefs(item, fn)       the item with fn(ref) for each of its references
//   refsOf(item)            its references, a list
//   shapeOf(item, { at, control, targets, name }, state)     its element; null: it is none of these. at(ref): the row as
//                           a field (rows.js) whose path is the state's; control(ref, label): its control, called so if a label is given; targets, name: routes.js's

import { Forms } from './envelopes.js';
import { lfoDrawing } from './lfo.js';
import { routes } from './routes.js';
import { specOf } from './rows.js';
import { Rows, scalingDrawing } from './scaling.js';

const over = (o, fn) => Object.fromEntries(Object.entries(o).filter(([, ref]) => ref !== undefined).map(([k, ref]) => [k, fn(ref)]));

export function mapRefs(item, fn) {
	if (item.stages) return { ...item, stages: item.stages.map(fn) };
	if (item.lfo) return { ...item, lfo: over(item.lfo, fn) };
	if (item.scaling) return { ...item, scaling: over(item.scaling, fn) };
	if (item.routes) return { ...item, routes: item.routes.map(r => over(r, fn)) };
	return fn(item);
}
export function refsOf(item) {
	const refs = [];
	mapRefs(item, ref => refs.push(ref));
	return refs;
}

export function shapeOf(item, { at, control, targets, name }, state) {
	const spec = ref => ({ ...specOf(at(ref)), path: at(ref).path });
	const { label } = item;
	if (item.stages) return Forms[item.form].draw({ label, stages: item.stages.map((ref, i) => ({ ...spec(ref), control: control(ref, Forms[item.form].short?.[i]) })) }, state);
	if (item.lfo) return lfoDrawing({ label, ...over(item.lfo, at) }, state);
	if (item.scaling) return scalingDrawing({ label, rows: Rows.map(name => at(item.scaling[name])) }, state);
	if (item.routes) return routes({ targets, name, routes: item.routes.map(r => ({ ...over(r, at), depth: spec(r.depth) })) }, state);
	return null;
}
