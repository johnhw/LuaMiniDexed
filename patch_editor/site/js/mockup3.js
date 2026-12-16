// Mock-up 3: the whole editor. A tab for each TG and one for the
// performance (its settings and the effects), on one state: undo and redo
// cover every tab, and go to the tab of what they change. The edit is kept
// in the browser (local storage), so a reload loses nothing; Reset goes
// back to the demo performance (demo/performance.json, eight ROM voices).
//
// Each TG tab's label has mute (M) and solo (S): the session's, not the
// edit's, so they are not undone and not kept. (Nothing plays yet: step 7.)
//
//   Alt+1 .. Alt+8   a TG's tab; Alt+0: the performance's
//   Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y   undo, redo

import createEngine from '../engine.mjs';
import { loadSchema } from './schema.js';
import { createState } from './state.js';
import { renderTab } from './ui/render.js';
import { algorithmWidget } from './ui/algorithm.js';
import { patchSelector } from './ui/patch.js';

const Store = 'minidexed-editor';	// local storage: { version, edit }
const StoreVersion = 1;
const TGs = 8;

const engine = await createEngine();
if (!engine._ed_init(48000, TGs, 16, 0)) throw new Error('the engine did not start');
const schema = await loadSchema('schema.json', engine);
const layout = await (await fetch('layout.json')).json();
// the banks to pick voices from: the ROM (DX7 banks loaded: step 5)
const banks = [await (await fetch('demo/rom.json')).json()];

// A TG: each setting at its default, then the file's (its voice included)
function fullTG(file = {}) {
	const tg = {};
	for (const f of schema.sections.tg.values()) {
		if (f.path === 'voice_data') continue;
		const keys = f.path.split('.');
		let o = tg;
		for (const k of keys.slice(0, -1)) o = o[k] ??= {};
		o[keys.at(-1)] = structuredClone(f.default);
	}
	const merge = (to, from) => {
		for (const [k, v] of Object.entries(from))
			if (v && typeof v === 'object' && !Array.isArray(v) && to[k] && typeof to[k] === 'object') merge(to[k], v);
			else to[k] = structuredClone(v);
	};
	merge(tg, file);
	return tg;
}
// The edit, from a performance file's table (effects and the performance's
// own settings as the file has them: what it leaves out has its default)
function editOf(perf) {
	const edit = { effects: structuredClone(perf.effects ?? {}), tg: [] };
	for (const f of schema.sections.performance.values()) {
		const keys = f.path.split('.');
		let from = perf, to = edit;
		for (const k of keys.slice(0, -1)) { from = from?.[k]; to = to[k] ??= {}; }
		to[keys.at(-1)] = structuredClone(from?.[keys.at(-1)] ?? f.default);
	}
	for (let t = 0; t < TGs; t++) edit.tg.push(fullTG(perf.tg?.[t]));
	return edit;
}
async function demo() {
	return editOf(await (await fetch('demo/performance.json')).json());
}
function kept() {
	try {
		const s = JSON.parse(localStorage.getItem(Store));
		return s?.version === StoreVersion ? s.edit : null;
	} catch { return null; }
}

const state = createState(kept() ?? await demo());

// kept, a moment after each change
let saving = null;
state.watch('*', () => {
	clearTimeout(saving);
	saving = setTimeout(() => localStorage.setItem(Store, JSON.stringify({ version: StoreVersion, edit: state.root })), 300);
});

// ---- the tabs

// the layout's widgets: the patch selector, and the algorithm's diagram
const widgets = {
	patch: (item, root) => patchSelector(banks, state, root),
	algorithm: (item, root, control) => algorithmWidget(engine, control, state, root),
};

const page = document.getElementById('page');
const nav = document.getElementById('tabs');
const tabs = new Map();		// id -> { label, element (made when first shown), make }
const session = { mute: new Set(), solo: new Set() };
let shown = null;

function addTab(id, make, label) {
	tabs.set(id, { label, element: null, make });
	label.addEventListener('click', e => { if (!e.target.closest('.ms')) show(id); });
	nav.append(label);
}
function show(id) {
	if (shown === id) return;
	const t = tabs.get(id);
	if (!t.element) {
		t.element = t.make();
		page.append(t.element);
	}
	for (const [k, o] of tabs) {
		o.label.classList.toggle('on', k === id);
		o.label.setAttribute('aria-selected', k === id);
		if (o.element) o.element.hidden = k !== id;
	}
	shown = id;
}

function mutesolo() {
	for (let t = 0; t < TGs; t++) {
		const label = tabs.get(`tg${t}`).label;
		const silent = session.mute.has(t) || (session.solo.size > 0 && !session.solo.has(t));
		label.classList.toggle('silent', silent);
		label.querySelector('.m').classList.toggle('lit', session.mute.has(t));
		label.querySelector('.s').classList.toggle('lit', session.solo.has(t));
	}
}

for (let t = 0; t < TGs; t++) {
	const label = document.createElement('div');
	label.className = 'tablabel';
	label.setAttribute('role', 'tab');
	label.tabIndex = 0;
	const top = document.createElement('div');
	top.className = 'top';
	const title = document.createElement('span');
	title.textContent = layout.tg.title.replace('{tgn}', t + 1);
	const ms = document.createElement('span');
	ms.className = 'ms';
	for (const [cls, set, hint] of [['m', 'mute', 'Mute'], ['s', 'solo', 'Solo (with others: those alone)']]) {
		const b = document.createElement('button');
		b.className = cls;
		b.textContent = cls.toUpperCase();
		b.title = hint;
		b.addEventListener('click', () => {
			const s = session[set];
			s.has(t) ? s.delete(t) : s.add(t);
			mutesolo();
		});
		ms.append(b);
	}
	top.append(title, ms);
	const name = document.createElement('div');
	name.className = 'voice';
	const showName = () => { name.textContent = state.get(`tg.${t}.voice_data.name`) ?? ''; };
	state.watch(`tg.${t}.voice_data.name`, showName);
	showName();
	label.append(top, name);
	label.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); show(`tg${t}`); } });
	addTab(`tg${t}`, () => renderTab(layout.tg, schema, state, { tg: t, tgn: t + 1 }, widgets), label);
}
{
	const label = document.createElement('div');
	label.className = 'tablabel perf';
	label.setAttribute('role', 'tab');
	label.tabIndex = 0;
	label.textContent = layout.performance.title;
	label.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); show('perf'); } });
	addTab('perf', () => renderTab(layout.performance, schema, state, {}), label);
}
mutesolo();
show('tg0');

// ---- undo and redo: to the tab of the change, and what it changed flashes

const tabOf = path => {
	const m = /^tg\.(\d+)\./.exec(path);
	return m ? `tg${m[1]}` : 'perf';
};
function reveal(step) {
	if (!step) return;
	show(tabOf(step.changes[0].path));
	requestAnimationFrame(() => {
		let first = null;
		for (const c of step.changes) {
			const el = tabs.get(shown).element.querySelector(`[data-path="${CSS.escape(c.path)}"]`);
			if (!el || el.closest('[hidden]')) continue;
			first ??= el;
			el.classList.remove('flash');
			void el.offsetWidth;		// (to start the animation again)
			el.classList.add('flash');
		}
		const box = first?.getBoundingClientRect();
		if (box && (box.top < 0 || box.bottom > innerHeight)) first.scrollIntoView({ block: 'center' });
	});
}

const undo = document.getElementById('undo'), redo = document.getElementById('redo');
const status = document.getElementById('status');
const refresh = () => {
	undo.disabled = !state.canUndo();
	redo.disabled = !state.canRedo();
	const last = state.history().at(-1);
	status.textContent = last ? (last.changes.length === 1 ? last.changes[0].path : last.label) : '';
};
state.watch('#history', refresh);
undo.addEventListener('click', () => reveal(state.undo()));
redo.addEventListener('click', () => reveal(state.redo()));
document.addEventListener('keydown', e => {
	if (e.target.tagName === 'INPUT') return;
	const k = e.key.toLowerCase();
	if ((e.ctrlKey || e.metaKey) && k === 'z') { e.preventDefault(); reveal(e.shiftKey ? state.redo() : state.undo()); }
	else if ((e.ctrlKey || e.metaKey) && k === 'y') { e.preventDefault(); reveal(state.redo()); }
	else if (e.altKey && /^Digit[0-9]$/.test(e.code)) {
		const n = +e.code.slice(5);
		if (n === 0) show('perf');
		else if (n <= TGs) show(`tg${n - 1}`);
		e.preventDefault();
	}
});

document.getElementById('reset').addEventListener('click', async () => {
	if (!confirm('Go back to the demo performance? The edit and its undo history are lost.')) return;
	clearTimeout(saving);
	localStorage.removeItem(Store);
	location.reload();
});
const theme = document.getElementById('theme');
theme.addEventListener('click', () => {
	const dark = document.documentElement.dataset.theme !== 'dark';
	document.documentElement.dataset.theme = dark ? 'dark' : '';
	theme.textContent = dark ? 'Light' : 'Dark';
});
refresh();
window.editor = { state, schema, show, session };
