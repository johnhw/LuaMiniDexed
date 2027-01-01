// The live page (live.html): the synth on a Pi as it is now, over MIDI. It
// is made of what the Pi says it has (remote.js), so it is right for whichever
// synth core is in the kernel, and for the user's own ways (synth.params): no
// parameter is known here. A tab for each TG, one for the effects, and one for
// the modulation (matrix.js).
//
// What is changed here is sent as it changes: the last value of each, one
// request at a time, so a slow cable is not overrun; the Pi's answer has the
// value it now has. What changes there (its menus, a CC, a script) is told
// for the tab shown. Undo and redo are for what was changed here, and end
// where another voice or performance is loaded. The Pi's own menus can undo it
// too. How a value reads is the Pi's text for it, once it has come.

import { createState, scope } from './state.js';
import { Ways } from './links.js';
import { outputOf, piProtocol } from './topi.js';
import { MostNames, connectSynth, parameters, sliderSpec } from './remote.js';
import { matrixNames, matrixTab } from './matrix.js';
import { el } from './ui/el.js';
import { arrange } from './ui/panel.js';
import { fieldOf, showCalled, targetsOf } from './ui/rows.js';
import { refsOf, shapeOf } from './ui/shapes.js';
import { endRun, slider } from './ui/slider.js';
import { field } from './ui/field.js';
import { coalesce, prefs } from './util.js';

const by = id => document.getElementById(id);
const way = by('way'), address = by('address'), out = by('out'), connect = by('connect'), page = by('page'), nav = by('tabs');
const undo = by('undo'), redo = by('redo');
const say = (text, bad = false) => { by('status').textContent = text; by('status').classList.toggle('bad', bad); };
const kept = prefs('minidexed-editor-topi', { output: '' });	// (the editor's too)
const ways = prefs('minidexed-live-way', { way: 'midi', address: 'minidexed.local', known: [] });
const described = prefs('minidexed-live', { hash: 0, size: 0, text: '' });	// (what the last Pi had: remote.js)

const schema = await fetch('schema.json').then(r => r.json());
const Pi = piProtocol(schema.sysex);
const sender = Pi.createSender();
let live = null;		// what is connected: createLive's

function fill() {
	const names = sender.outputs;
	const was = out.value || kept.output;
	out.replaceChildren(...names.map(n => new Option(n, n)));
	if (names.length) out.value = outputOf(names, was);
	out.disabled = !names.length;
}
sender.onChange = fill;

// The ways that this browser has; what each asks for beside it
way.replaceChildren(new Option('MIDI port', 'midi'), ...Object.entries(Ways).filter(([, w]) => w.there()).map(([id, w]) => new Option(w.label, id)));
way.value = ways.way;
if (!way.value) way.value = 'midi';
address.value = ways.address;
function showWay() {
	out.hidden = way.value !== 'midi';
	address.hidden = way.value !== 'network';
	by('addresses').replaceChildren(...ways.known.map(a => new Option(a)));
}
way.addEventListener('change', showWay);
address.addEventListener('keydown', e => { if (e.key === 'Enter') connect.click(); });
showWay();

let port = null;		// the way's (links.js), not a MIDI port
function dropPort() {
	if (port) sender.remove(port);
	port?.close();
	port = null;
}
// The output to talk to: the chosen MIDI port's name, or a port opened the other way
async function output() {
	if (way.value === 'midi') {
		if (!sender.outputs.length) {
			await sender.open();
			fill();
			if (!sender.outputs.length) throw new Error('no MIDI outputs: connect the Pi (or its MIDI interface)');
		}
		return out.value;
	}
	const opened = await Ways[way.value].open(address.value);
	port = opened;
	port.onclose = () => { if (port === opened) { dropPort(); live?.lost(new Error('the connection has ended')); } };
	sender.add(port);
	if (way.value === 'network') {
		ways.address = address.value.trim();
		ways.known = [ways.address, ...ways.known.filter(a => a !== ways.address)].slice(0, 8);
	}
	return port.name;
}

connect.addEventListener('click', async () => {
	connect.disabled = true;
	try {
		live?.close();
		live = null;
		page.inert = by('volume').inert = true;		// (what it shows goes nowhere, until there is a Pi again)
		dropPort();
		const to = await output();
		say('Asking what it has…');
		const synth = await connectSynth(Pi, sender, to, { kept: described,
			progress: (done, total) => say(`Asking what it has… ${Math.round(100 * done / total)}%`) });
		described.save();
		if (way.value === 'midi') {
			kept.output = to;
			kept.save();
		}
		ways.way = way.value;
		ways.save();
		showWay();
		live = createLive(synth);
		say(titleOf(synth.description));
	} catch (e) {
		dropPort();
		say(`Not connected: ${e.message}.`, true);
	}
	connect.disabled = false;
});

const titleOf = ({ core, build }) => `${core.label ?? core.name}${build ? `, ${build}` : ''}`;

function createLive(synth) {
	const { description } = synth;
	const title = titleOf(description);
	const lists = description.lists ?? {};
	const state = createState({}, { flat: true });
	const texts = new Map();	// name -> { v, text }: as the Pi shows value v
	const ranges = new Map();	// name -> its range now, where it is not the description's
	const remake = new Map();	// name -> makes its control again (another range)
	const banks = new Map();	// a synth's and a number -> synth.bank's promise, until another tab is shown
	const synths = description.synths ?? [];	// (more than one: each TG says which it plays)
	const played = t => state.get(`tg${t}.synth`) ?? description.core.name;
	const same = (a, b) => JSON.stringify(a) === JSON.stringify(b);

	// ---- what the Pi says, in the state

	let theirs = false;		// (the state is being set to what the Pi says)
	function took({ values = {}, texts: shown = {}, ranges: now = {} }, wanted = () => true) {
		theirs = true;
		let another = false;	// (a voice or performance loaded there: the steps here are of the one before)
		for (const name of new Set([...Object.keys(values), ...Object.keys(shown)])) {
			if (!wanted(name)) continue;
			const v = values[name] ?? state.get(name);
			const text = shown[name], was = state.get(name);
			if (/^tg\d+\.(bank|voice|voice_name)$/.test(name) && was !== undefined && was !== v) another = true;
			if (text === undefined || text === String(v)) texts.delete(name);
			else texts.set(name, { v, text });
			const range = now[name];
			if (!same(range, ranges.get(name))) {
				if (range) ranges.set(name, range); else ranges.delete(name);
				remake.get(name)?.();
			}
			state.put(name, v);	// (heard even if it is the same: its text may be new)
		}
		theirs = false;
		if (another) state.forget();
	}

	// ---- what is changed here, to the Pi

	const pending = new Map();	// name -> the value to send
	let sending = false, sent = [];	// (sent: the names being set)
	// what a watch tells: but for what was changed here since, which is newer
	const told = answer => { heard = Date.now(); took(answer, name => !pending.has(name) && !sent.includes(name)); };
	async function send() {
		if (sending) return;
		sending = true;
		while (pending.size && live === self) {
			const some = [...pending].slice(0, MostNames);
			sent = some.map(([name]) => name);
			for (const name of sent) pending.delete(name);
			try {
				const answer = await synth.set(some.flat());
				took(answer, name => !pending.has(name));	// (changed again: the next answer's)
				const wrong = Object.values(answer.errors ?? {});
				if (wrong.length) say(`${wrong[0]}.`, true);
				else if (by('status').classList.contains('bad')) say(title);
			} catch (e) {
				if (e.status === Pi.Status.busy) {	// (loading a performance: soon done)
					for (const [name, v] of some) if (!pending.has(name)) pending.set(name, v);
					await new Promise(r => setTimeout(r, 300));
				} else {			// (the page has what the Pi has not: asked for again)
					say(`Not set: ${e.message}.`, true);
					try { took(await synth.get(sent), name => !pending.has(name)); } catch (e) { lost(e); }
				}
			}
		}
		sending = false;
		sent = [];
	}
	function change(name, v) {
		if (v === undefined) return;	// (undone to what it was before the Pi said)
		pending.set(name, v);
		queueMicrotask(send);
	}
	state.watch('*', (v, name) => { if (!theirs && name !== '#history') change(name, v); });

	// ---- a parameter's control

	// It waits until the Pi has said its value (by a MIDI cable a tab takes some seconds), or for one that
	// has none until the Pi has said all it will. on: a scope, for the time that it is there
	const Quiet = 2000;		// ms with nothing told: that was all
	let heard = 0;
	function control(row, on) {
		const holder = el('div', 'waiting');
		holder.inert = true;
		const known = () => { holder.inert = false; holder.className = ''; };
		const wait = () => {
			if (!holder.inert || live !== self) return;
			if (state.get(row.name) !== undefined || (heard && Date.now() - heard > Quiet)) known();
			else setTimeout(wait, Quiet / 4);
		};
		let s = null;
		const make = () => {
			s?.stop();
			s = scope(state);
			s.watch(row.name, v => { if (v !== undefined) known(); });
			const range = ranges.get(row.name);
			const spec = sliderSpec({ ...row, ...range }, lists, n => {
				const t = texts.get(row.name);
				return t && t.v === n ? t.text : undefined;
			});
			holder.replaceChildren(spec ? slider(spec, s, row.name)
				: field({ label: row.label, size: row.size ?? 64, default: row.default }, s, row.name));
		};
		remake.set(row.name, make);
		on.push(() => { s.stop(); if (remake.get(row.name) === make) remake.delete(row.name); });
		make();
		queueMicrotask(wait);
		return holder;
	}

	// The bank and the voice of TG t, by name. Another voice ends what can be
	// undone here (its parameters are another's)
	function pickers(t, on) {
		const bankName = `tg${t}.bank`, voiceName = `tg${t}.voice`, calledName = `tg${t}.voice_name`;
		const bank = el('select', 'pick'), voice = el('select', 'pick');
		bank.setAttribute('aria-label', 'Bank');
		voice.setAttribute('aria-label', 'Voice');
		const show = async () => {
			const b = state.get(bankName), v = state.get(voiceName);
			if (b === undefined || v === undefined) return;
			const i = synths.findIndex(x => x.name === played(t)) + 1, key = `${i} ${b}`;
			if (!banks.has(key)) banks.set(key, synth.bank(b, i));
			const asked = banks.get(key);
			let got;
			try { got = await asked; } catch (e) {
				if (banks.get(key) === asked) banks.delete(key);
				return say(`Bank ${b}: ${e.message}.`, true);
			}
			if (b !== state.get(bankName) || v !== state.get(voiceName)) return;	// (another by now, which shows itself)
			const { banks: all, voices } = got;
			bank.replaceChildren(...all.map(([n, name]) => new Option(`${n}  ${name}`, n)));
			voice.replaceChildren(...voices.flatMap((name, i) => (name || i + 1 === v ? [new Option(`${i + 1}  ${name}`, i + 1)] : [])));
			bank.value = b;
			// (a performance may have a voice of its own, not the bank's of that number: said, and the bank's can be picked)
			const called = state.get(calledName)?.trim(), own = called !== undefined && called !== voices[v - 1]?.trim();
			if (own) voice.prepend(new Option(`${called} (the performance's own)`, ''));
			voice.value = own ? '' : v;
		};
		const later = coalesce(show, queueMicrotask);
		for (const name of [bankName, voiceName, calledName]) on.push(state.watch(name, later));
		bank.addEventListener('change', () => { state.forget(); change(bankName, +bank.value); });
		voice.addEventListener('change', () => { state.forget(); change(voiceName, +voice.value); });
		return el('div', 'pickers', bank, voice);
	}

	// What is made of several parameters: pale until the Pi has said them all
	function waits(box, rows, s) {
		const known = () => { box.inert = rows.some(r => state.get(r.name) === undefined); box.classList.toggle('waiting', box.inert); };
		for (const r of rows) s.watch(r.name, known);
		known();
		return box;
	}
	// (an envelope's controls wait each for its own; its drawing for all)
	function shape(it, params, on) {
		const s = scope(state), box = shapeOf(it, { at: r => fieldOf(r), control: (r, label) => control(label ? { ...r, label } : r, on), targets: targetsOf(params), name: path => path }, s);
		on.push(s.stop);
		if (box) waits(it.stages ? box.firstChild : box, refsOf(it), s);
		return box;
	}

	// (a row that does something only while another beside it has a value)
	function only(it, element, on) {
		if (!it.when) return element;
		const other = it.name.slice(0, -it.path.length) + it.when.path;
		const show = v => { element.hidden = v !== undefined && v !== it.when.is; };
		on.push(state.watch(other, show));
		show(state.get(other));
		return element;
	}

	// A card of the page (panel.js's arrange), of a group. top: what goes first in it. (Which voice it is
	// goes there, with the voice: not with the TG's settings)
	function card({ of, label, items }, t, on, params, top = []) {
		const [bank, voice, name] = ['bank', 'voice', 'voice_name'].map(x => `tg${t}.${x}`);
		const heading = el('h2', '', label), section = el('section', 'group', el('div', 'title', heading), el('div', 'items', ...top,
			...items.filter(it => ![bank, voice, name].includes(it.name)).map(it => shape(it, params, on) ?? only(it, control(it, on), on))));
		if (of.called) {
			const s = scope(state), at = p => of.rows.find(r => r.path === p);
			on.push(s.stop);
			showCalled(section, heading, of, of.n, p => [at(p).name, at(p).default], s);
		}
		return section;
	}

	// ---- the tabs: what each has (the kinds of group), and watches

	const tabs = new Map();		// id -> { label, element, make(on), watch, on: what to call as it goes }
	let shown = null;
	const always = ['master_volume', ...Array.from({ length: description.tgs }, (_, i) => `tg${i + 1}.voice_name`),
		...synths.length ? Array.from({ length: description.tgs }, (_, i) => `tg${i + 1}.synth`) : []];
	function addTab(id, label, make, watch) {
		label.tabIndex = 0;
		label.setAttribute('role', 'tab');
		label.addEventListener('click', () => show(id));
		label.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); show(id); } });
		tabs.set(id, { label, element: null, make, watch, on: [] });
		nav.append(label);
	}
	const made = (t, kinds, on) => {
		const groups = parameters(description, t, played(t)).filter(g => g.rows.length);
		// (as panel.js's targetsOf has them: by their names within the voice)
		const params = groups.filter(g => g.of === 'voice').flatMap(g => g.rows.map(row => ({ row, group: g, path: row.name.replace(`tg${t}.voice.`, '') })));
		const area = (kind, fits) => el('div', `area area-${kind}`, ...arrange(groups.filter(fits)).map((c, i) => card(c, t, on, params, kind === 'voice' && i === 0
			? [pickers(t, on), control(groups.flatMap(x => x.rows).find(r => r.name === `tg${t}.voice_name`), on)] : [])));
		return el('div', 'tab', ...kinds.flatMap(kind => {
			// (parts that are many and alike: an array of their own)
			const many = [...new Map(groups.filter(g => g.of === kind && g.by).map(g => [g.name, g.by]))].map(([name, by]) => {
				const a = area('array', g => g.of === kind && g.name === name);
				a.style.setProperty('--across', by);
				return a;
			});
			return [area(kind, g => g.of === kind && !g.by), ...many];
		}));
	};
	async function show(id) {
		const tab = tabs.get(id);
		if (!tab.element) {
			tab.element = tab.make(tab.on);
			page.append(tab.element);
		}
		shown = id;
		banks.clear();		// (a voice may have been stored there since: asked for again)
		heard = 0;
		for (const [k, x] of tabs) {
			x.label.classList.toggle('on', k === id);
			x.label.setAttribute('aria-selected', k === id);
			if (x.element) x.element.hidden = k !== id;
		}
		try {
			await synth.watch([...tab.watch, ...always], told);
		} catch (e) {
			if (live === self && shown === id) lost(e);
		}
	}
	function lost(e) {
		if (live !== self) return;
		page.inert = by('volume').inert = true;
		say(`Lost: ${e.message}. Connect asks again.`, true);
	}
	synth.onLost = lost;

	nav.replaceChildren();
	page.replaceChildren();
	page.inert = by('volume').inert = false;
	for (let t = 1; t <= description.tgs; t++) {
		const name = el('div', 'voice');
		state.watch(`tg${t}.voice_name`, v => { name.textContent = v; });
		addTab(`tg${t}`, el('div', 'tablabel', el('div', 'top', `TG ${t}`), name), on => made(t, ['voice', 'tg'], on), [`tg${t}.`]);
	}
	// (a TG plays another synth: its tab is another, made when it is next shown)
	for (let t = 1; synths.length && t <= description.tgs; t++) {
		let was = description.core.name;
		state.watch(`tg${t}.synth`, v => {
			if (v === undefined || v === was) return;
			was = v;
			const tab = tabs.get(`tg${t}`);
			state.forget();
			for (const stop of tab.on.splice(0)) stop();
			tab.element?.remove();
			tab.element = null;
			if (shown === `tg${t}`) show(shown);
		});
	}
	const effects = parameters(description, 1).filter(g => g.of === 'effects');
	addTab('effects', el('div', 'tablabel', el('div', 'top', 'Effects'), el('div', 'voice')), on => made(1, ['effects'], on),
		effects.map(g => g.rows[0].name.replace(/[^.]+$/, '')));
	if (description.mod) addTab('matrix', el('div', 'tablabel', el('div', 'top', 'Matrix'), el('div', 'voice')),
		() => matrixTab(description, state, say), matrixNames(description));
	const volume = parameters(description, 1).flatMap(g => g.rows).find(r => r.name === 'master_volume');
	by('volume').replaceChildren(...(volume ? [control(volume, [])] : []));

	const history = () => { undo.disabled = !state.canUndo(); redo.disabled = !state.canRedo(); };
	state.watch('#history', history);
	history();

	const self = {
		state, synth, show, lost,
		undo: () => { endRun(); state.undo(); },
		redo: () => { endRun(); state.redo(); },
		close: () => { synth.close(); },
	};
	queueMicrotask(() => show('tg1'));	// (once live is this)
	return self;
}

undo.addEventListener('click', () => live?.undo());
redo.addEventListener('click', () => live?.redo());
document.addEventListener('keydown', e => {
	if (e.target.tagName === 'INPUT' || !(e.ctrlKey || e.metaKey)) return;
	const k = e.key.toLowerCase();
	if (k !== 'z' && k !== 'y') return;
	e.preventDefault();
	if (k === 'y' || e.shiftKey) live?.redo(); else live?.undo();
});
Object.defineProperty(window, 'live', { get: () => live });
