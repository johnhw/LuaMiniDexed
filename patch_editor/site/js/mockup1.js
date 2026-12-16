// Mock-up 1: the slider with every kind of value. The specs here are
// written by hand from the Pi's tables (tgparam.h, patch.lua, effect_*.cpp);
// later, schema.json gives them.

import { createState } from './state.js';
import { slider } from './ui/slider.js';
import { field } from './ui/field.js';

const Groups = [
	{
		title: 'Continuous',
		note: '64 or more steps: slides freely.',
		items: [
			{ path: 'op.level', label: 'Output level', min: 0, max: 99, default: 99, hint: 'An operator: 0 to 99' },
			{ path: 'op.fine', label: 'Fine', min: 0, max: 99, default: 0 },
			{ path: 'tg.volume', label: 'Volume', min: 0, max: 127, default: 100 },
			{ path: 'tg.pan', label: 'Pan', min: 0, max: 127, default: 64, format: 'pan' },
			{ path: 'eq.low_gain', label: 'EQ low gain', min: -18, max: 18, step: 0.5, default: 0, unit: 'dB',
			  hint: 'Signed: it fills from 0' },
			{ path: 'delay.feedback', label: 'Delay feedback', min: 0, max: 0.95, step: 0.01, default: 0.5 },
		],
	},
	{
		title: 'Frequencies and times',
		note: 'Logarithmic: each step multiplies.',
		items: [
			{ path: 'chorus.rate', label: 'Chorus rate', min: 0.05, max: 5, step: 1.06, default: 0.6, unit: 'Hz', log: true },
			{ path: 'delay.time_left', label: 'Delay left', min: 1, max: 2000, step: 1.03, default: 375, unit: 'ms', log: true },
			{ path: 'eq.high_freq', label: 'EQ high', min: 20, max: 20000, step: 1.06, default: 8000, unit: 'Hz', log: true },
		],
	},
	{
		title: 'Detents',
		note: 'Fewer than 64 steps: one at a time.',
		items: [
			{ path: 'voice.algorithm', label: 'Algorithm', min: 1, max: 32, default: 1 },
			{ path: 'voice.feedback', label: 'Feedback', min: 0, max: 7, default: 0 },
			{ path: 'op.detune', label: 'Detune', min: -7, max: 7, default: 0 },
			{ path: 'voice.transpose', label: 'Transpose', min: -24, max: 24, default: 0 },
			{ path: 'op.velocity', label: 'Velocity sens.', min: 0, max: 7, default: 0 },
			{ path: 'dattorro.size', label: 'Dattorro size', min: 0.25, max: 2, step: 0.05, default: 1,
			  hint: 'Detents of 0.05' },
		],
	},
	{
		title: 'Choices',
		note: 'A menu, or every choice shown.',
		items: [
			{ path: 'voice.lfo.wave', label: 'LFO wave', choices: ['triangle', 'saw_down', 'saw_up', 'square', 'sine', 'sample_hold'],
			  store: 'name', default: 'triangle' },
			{ path: 'op.left_curve', label: 'Left curve', choices: ['-lin', '-exp', '+exp', '+lin'], store: 'name', default: '-lin' },
			{ path: 'op.right_curve', label: 'Right curve', choices: ['-lin', '-exp', '+exp', '+lin'], store: 'name', default: '-lin',
			  expand: true, hint: 'The same kind of value, each choice shown' },
			{ path: 'reverb.type', label: 'Reverb', choices: ['plate', 'dattorro'], default: 0 },
			{ path: 'op.mode', label: 'Oscillator', choices: ['ratio', 'fixed'], store: 'name', default: 'ratio', expand: true },
		],
	},
	{
		title: 'Switches',
		note: 'Two choices, off and on: a click swaps them.',
		items: [
			{ path: 'voice.lfo.sync', label: 'LFO key sync', choices: ['off', 'on'], store: 'bool', default: true },
			{ path: 'dattorro.freeze', label: 'Freeze', choices: ['off', 'on'], default: 0 },
			{ path: 'op.on', label: 'Operator on', choices: ['off', 'on'], store: 'bool', default: true, expand: true },
		],
	},
	{
		title: 'Text',
		note: "The voice's name: 10 characters, those a DX7 shows.",
		items: [
			{ path: 'voice.name', kind: 'text', label: 'Name', size: 10, default: 'E.PIANO 1' },
		],
	},
];

// the state: each value at its default
const root = {};
const state = createState(root);
const specs = new Map();
for (const g of Groups)
	for (const s of g.items) {
		specs.set(s.path, s);
		let o = root;
		const keys = s.path.split('.');
		for (const k of keys.slice(0, -1)) o = o[k] ??= {};
		o[keys.at(-1)] = s.default;
	}

// the groups
const groups = document.getElementById('groups');
for (const g of Groups) {
	const sec = document.createElement('section');
	sec.innerHTML = `<h2></h2><p class="note"></p>`;
	sec.querySelector('h2').textContent = g.title;
	sec.querySelector('.note').textContent = g.note;
	for (const s of g.items) sec.append(s.kind === 'text' ? field(s, state, s.path) : slider(s, state, s.path));
	groups.append(sec);
}

// undo, redo, the history and the state
const undoButton = document.getElementById('undo'), redoButton = document.getElementById('redo');
const history = document.getElementById('history'), pre = document.getElementById('state');
const shown = v => typeof v === 'number' ? String(Number(v.toFixed(3))) : JSON.stringify(v);

function refresh() {
	undoButton.disabled = !state.canUndo();
	redoButton.disabled = !state.canRedo();
	history.replaceChildren();
	const steps = [...state.history().map(s => [s, false]), ...[...state.future()].reverse().map(s => [s, true])];
	for (const [s, u] of steps.reverse().slice(0, 40)) {
		const li = document.createElement('li');
		if (u) li.className = 'undone';
		const c = s.changes;
		const what = c.length === 1 ? (specs.get(c[0].path)?.label ?? c[0].path) : `${s.label} (${c.length})`;
		const change = c.length === 1 ? `${shown(c[0].old)} → ${shown(c[0].value)}` : '';
		li.innerHTML = '<span></span><span></span>';
		li.children[0].textContent = what;
		li.children[1].textContent = change;
		history.append(li);
	}
	pre.textContent = JSON.stringify(root, (k, v) => typeof v === 'number' ? Number(v.toFixed(4)) : v, 1);
}
state.watch('#history', refresh);
state.watch('*', () => { pre.textContent = JSON.stringify(root, (k, v) => typeof v === 'number' ? Number(v.toFixed(4)) : v, 1); });

const undo = () => state.undo(), redo = () => state.redo();

undoButton.addEventListener('click', undo);
redoButton.addEventListener('click', redo);
document.addEventListener('keydown', e => {
	if (e.target.tagName === 'INPUT') return;
	const k = e.key.toLowerCase();
	if ((e.ctrlKey || e.metaKey) && k === 'z') { e.preventDefault(); e.shiftKey ? redo() : undo(); }
	else if ((e.ctrlKey || e.metaKey) && k === 'y') { e.preventDefault(); redo(); }
});

const themeButton = document.getElementById('theme');
themeButton.addEventListener('click', () => {
	const dark = document.documentElement.dataset.theme !== 'dark';
	document.documentElement.dataset.theme = dark ? 'dark' : '';
	themeButton.textContent = dark ? 'Light' : 'Dark';
});

refresh();
