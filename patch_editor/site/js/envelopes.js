// The envelope, alone: E.PIANO 1's pitch EG and its six operators' EGs,
// each an envelope (ui/envelope.js) on the one state, with undo.

import createEngine from '../engine.mjs';
import { loadSchema } from './schema.js';
import { createState } from './state.js';
import { envelope } from './ui/envelope.js';

const engine = await createEngine();
const schema = await loadSchema('schema.json', engine);
const voice = await (await fetch('demo/epiano1.json')).json();
const state = createState({ voice });

// the eight sliders' specs, from the schema's fields
const specs = (section, prefix, hint) => ['rates', 'levels'].map(what =>
	[0, 1, 2, 3].map(i => {
		const f = schema.sections[section].get(`${prefix}${what}.${i}`);
		return { label: `${what[0].toUpperCase()}${i + 1}`, min: f.min, max: f.max, default: f.default,
			hint: `${f.label}${what === 'rates' ? ': higher is faster' : ''}${hint}` };
	}));

const page = document.getElementById('page');
const note = document.createElement('p');
note.className = 'note';
note.textContent = 'Drag a point: up and down, its level; along, its rate (Shift: finer). '
	+ 'Double-click: its default. Focused, the arrows move it. Times are the engine\'s, at 44.1 kHz, '
	+ 'with no key scaling; each segment is as wide as the log of its time.';
page.append(note);

function group(title, spec, root) {
	const g = document.createElement('section');
	g.className = 'group';
	const t = document.createElement('div');
	t.className = 'title';
	const h = document.createElement('h2');
	h.textContent = title;
	t.append(h);
	g.append(t, envelope(spec, state, root));
	page.append(g);
}

const [pr, pl] = specs('voice', 'pitch_eg.', ' (50: no change)');
group('Pitch EG', { kind: 'pitch', label: 'Pitch EG', rates: pr, levels: pl }, 'voice.pitch_eg');
const [r, l] = specs('op', '', '');
for (let i = 0; i < 6; i++)
	group(`OP${i + 1}`, { kind: 'amp', label: `OP${i + 1} EG`, rates: r, levels: l }, `voice.ops.${i}`);

const undo = document.getElementById('undo'), redo = document.getElementById('redo');
const status = document.getElementById('status');
const refresh = () => {
	undo.disabled = !state.canUndo();
	redo.disabled = !state.canRedo();
	const last = state.history().at(-1);
	status.textContent = last ? (last.changes.length === 1 ? last.changes[0].path : last.label) : '';
};
state.watch('#history', refresh);
undo.addEventListener('click', () => state.undo());
redo.addEventListener('click', () => state.redo());
document.addEventListener('keydown', e => {
	if (e.target.tagName === 'INPUT') return;
	const k = e.key.toLowerCase();
	if ((e.ctrlKey || e.metaKey) && k === 'z') { e.preventDefault(); e.shiftKey ? state.redo() : state.undo(); }
	else if ((e.ctrlKey || e.metaKey) && k === 'y') { e.preventDefault(); state.redo(); }
});
const theme = document.getElementById('theme');
theme.addEventListener('click', () => {
	const dark = document.documentElement.dataset.theme !== 'dark';
	document.documentElement.dataset.theme = dark ? 'dark' : '';
	theme.textContent = dark ? 'Light' : 'Dark';
});
refresh();
window.editor = { state, schema };
