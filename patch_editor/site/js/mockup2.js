// Mock-up 2: one TG tab, built by render.js from schema.json (the Pi's
// tables) and layout.json. The TG holds E.PIANO 1 (demo/epiano1.json:
// patch.lua's table of the ROM voice) and every setting at its default.
// The engine is loaded for the voice bytes' ranges; it plays nothing yet.

import createEngine from '../engine.mjs';
import { loadSchema } from './schema.js';
import { createState } from './state.js';
import { renderTab } from './ui/render.js';

const engine = await createEngine();
const schema = await loadSchema('schema.json', engine);
const layout = await (await fetch('layout.json')).json();
const voice = await (await fetch('demo/epiano1.json')).json();

// a TG: each setting at its default, and the voice
const tg = {};
for (const f of schema.sections.tg.values()) {
	if (f.path === 'voice_data') continue;
	const keys = f.path.split('.');
	let o = tg;
	for (const k of keys.slice(0, -1)) o = o[k] ??= {};
	o[keys.at(-1)] = structuredClone(f.default);
}
tg.voice_data = voice;
const state = createState({ tgs: [tg] });

const vars = { tg: 0, tgn: 1 };
document.getElementById('page').append(renderTab(layout.tg, schema, state, vars));

// the tabs to come (mock-up 3)
const nav = document.getElementById('tabs');
for (let n = 1; n <= 8; n++) {
	const t = document.createElement('span');
	t.textContent = layout.tg.title.replace('{tgn}', n);
	if (n === 1) t.className = 'on';
	nav.append(t);
}

const undo = document.getElementById('undo'), redo = document.getElementById('redo');
const status = document.getElementById('status');
const refresh = () => {
	undo.disabled = !state.canUndo();
	redo.disabled = !state.canRedo();
	const last = state.history().at(-1);
	status.textContent = last ? `${last.changes.length === 1 ? last.changes[0].path : last.label}` : '';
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
window.editor = { state, schema };		// (for trying things in the console)
