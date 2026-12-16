// Mock-up 3: the whole editor. A tab for each TG and one for the
// performance (its settings and the effects), on one state: undo and redo
// cover every tab, and go to the tab of what they change. The edit is kept
// in the browser (local storage), so a reload loses nothing; Reset goes
// back to the demo performance (demo/performance.json, eight ROM voices).
//
// Nothing picked over is lost (library.js): a voice a pick or an import
// replaces is kept, and listed with the banks' voices; the performance
// another replaces is kept, and listed with the demo and those imported.
// The header picks and names the performance, and imports and exports it
// (a JSON performance file, notes/patch_editor_plan.md section 5), and
// exports the TGs' voices as a DX7 bank. Each TG's tab imports a JSON TG
// file (its settings and voice) or a DX7 file (a voice, into the TG; a
// bank, into the bank list), and exports the TG (JSON) or its voice (a
// DX7 single voice dump). A DX7 file has no operator extension: an export
// that leaves one out says what, and asks first. The kept lists and the
// banks loaded are kept in the browser with the edit.
//
// Each TG tab's label has mute (M) and solo (S): the session's, not the
// edit's, so they are not undone and not kept.
//
// It plays (sound.js, in an AudioWorklet: audio.js): the engine follows
// the edit as it changes, and the PC keyboard plays (keys.js) on the MIDI
// channel of the TG shown (of the last one shown, on the performance's
// tab), so every TG on that channel plays, as on the Pi; a TG whose
// channel is off plays alone. Space is the sustain pedal; the header has
// the master volume (as the Pi's, kept by the browser), the mod wheel and
// the pitch bend (it springs back), from the keyboard too. Esc: every note
// off, the controllers at rest.
//
//   Alt+1 .. Alt+8   a TG's tab; Alt+0: the performance's
//   Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y   undo, redo

import createEngine from '../engine.mjs';
import { loadSchema } from './schema.js';
import { createState } from './state.js';
import { renderTab } from './ui/render.js';
import { algorithmWidget } from './ui/algorithm.js';
import { patchSelector, pickVoice } from './ui/patch.js';
import { createBanks, createList, setTree, unison } from './library.js';
import { dx7 } from './dx7.js';
import { perfFiles } from './perffile.js';
import { startAudio } from './audio.js';
import { createSound } from './sound.js';
import { pcKeyboard } from './keys.js';
import { slider } from './ui/slider.js';

const Store = 'minidexed-editor';	// local storage: { version, edit, kept, perfs, banks }
const VolumeStore = 'minidexed-editor-volume';	// the master volume (the page's, not the edit's)
const StoreVersion = 1;
const TGs = 8;

const engine = await createEngine();
if (!engine._ed_init(48000, TGs, 16, 0)) throw new Error('the engine did not start');
const schema = await loadSchema('schema.json', engine);
const layout = await (await fetch('layout.json')).json();
const scratch = engine._malloc(16);
const DX7 = dx7(schema, { tx81zFreq: ext => { engine.HEAPU8.set(ext, scratch); return engine._ed_tx81z_freq(scratch); } });
const rom = await (await fetch('demo/rom.json')).json();

// the editor's files (perffile.js): read as the Pi reads them
const files = perfFiles(schema, DX7, { tgs: TGs });
function stored() {
	try {
		const s = JSON.parse(localStorage.getItem(Store));
		return s?.version === StoreVersion ? s : null;
	} catch { return null; }
}

const saved = stored();
const demo = files.read(await (await fetch('demo/performance.json')).text(), 'performance').value;
// the kept voices, and the performances to pick from
// the banks to pick voices from: the ROM, and those loaded
const banks = createBanks([rom], saved?.banks ?? []);
const kept = createList(saved?.kept ?? [], { names: () => banks.voices().map(v => v.name.trimEnd()) });
const perfs = createList(saved?.perfs ?? [{ label: demo.name, value: demo }]);
const state = createState(saved?.edit ?? structuredClone(demo));

// kept, a moment after each change. If the browser will not keep it (its
// storage full), the header says so until it does: a reload would lose
// what was not kept.
let saving = null, failed = false;
const unsaved = document.getElementById('unsaved');
function store() {
	try {
		localStorage.setItem(Store, JSON.stringify({ version: StoreVersion, edit: state.root, kept, perfs, banks }));
	} catch (e) {
		unsaved.textContent = 'Not saved';
		unsaved.title = `The browser did not keep the edit (${e.name}: its storage is likely full), so a reload would lose the changes since. Remove a loaded bank, or forget kept voices and performances, then change something; or export the performance.`;
		unsaved.hidden = false;
		if (!failed) alert(`The browser did not keep the edit: ${e.message}\n\nA reload would lose the changes from now on. Remove a loaded bank, or forget kept voices and performances; or export the performance.`);
		failed = true;
		return;
	}
	failed = false;
	unsaved.hidden = true;
}
const save = () => {
	clearTimeout(saving);
	saving = setTimeout(store, 300);
};
state.watch('*', save);
banks.watch(save);
kept.watch(save);
perfs.watch(save);

// ---- the sound: the engine follows the edit (a change at a time, or many
// at once: one sync for them all)

const audio = startAudio({ tgs: TGs });
const sound = createSound({ schema, DX7, engine, call: audio.call, tgs: TGs });
sound.sync(state.root);
{
	let queued = false;
	state.watch('*', () => {
		if (queued) return;
		queued = true;
		queueMicrotask(() => { queued = false; sound.sync(state.root); });
	});
	const button = document.getElementById('sound');
	const shown = () => {
		const on = audio.context.state === 'running';
		button.textContent = on ? 'Sound on' : 'Sound off';
		button.classList.toggle('on', on);
	};
	audio.context.addEventListener('statechange', shown);
	button.addEventListener('click', () => (audio.context.state === 'running' ? audio.context.suspend() : audio.context.resume()));
	audio.started.catch(e => { button.textContent = 'No sound'; button.disabled = true; button.title = e.message; });
	shown();
	document.getElementById('panic').addEventListener('click', () => panic());
}

// ---- files: a JSON file of the editor's format, or a DX7 file; in and out

const plain = v => JSON.parse(JSON.stringify(v));	// (undefined left out)

// a file the person picks: { name, bytes }, or null
function pickFile(accept) {
	return new Promise(resolve => {
		const input = Object.assign(document.createElement('input'), { type: 'file', accept });
		input.addEventListener('change', async () => {
			const file = input.files[0];
			resolve(file ? { name: file.name, bytes: new Uint8Array(await file.arrayBuffer()) } : null);
		});
		input.addEventListener('cancel', () => resolve(null));
		input.click();
	});
}
const isJSON = bytes => /^\s*\{/.test(new TextDecoder().decode(bytes.subarray(0, 64)));
// a JSON file of kind, read: its value (the edit, or a TG of it); null if
// it is not one (said). What was not valid is said, and its default used.
function fromJSON(file, kind) {
	let got;
	try {
		got = files.read(new TextDecoder().decode(file.bytes), kind);
	} catch (e) {
		alert(`${file.name} is ${e.message}.`);
		return null;
	}
	if (got.warnings.length)
		alert(`${file.name}: not valid, the default used:\n\n  ${got.warnings.join('\n  ')}`);
	return got.value;
}
function download(blob, name, ext) {
	const a = Object.assign(document.createElement('a'), {
		href: URL.createObjectURL(blob),
		download: `${String(name).trim().replace(/[\\/:*?"<>|]+/g, '_') || 'untitled'}.${ext}`,
	});
	a.click();
	setTimeout(() => URL.revokeObjectURL(a.href), 1000);
}
function saveFile(kind, body, name) {
	download(new Blob([files.text(kind, body)], { type: 'application/json' }), name, 'json');
}
// A DX7 file of voices (one: a single voice dump; more: a bank), if what
// it leaves out (the operators' extension) is all right with the person
function saveDX7(voices, name) {
	const lost = voices.flatMap(({ voice, what }) => DX7.lost(voice).map(l => `${what}${l}`));
	if (lost.length && !confirm(`A DX7 file has no operator extension. This one leaves out:\n\n  ${lost.join('\n  ')}\n\nExport it all the same?`)) return;
	try {
		const bytes = voices.length === 1 ? DX7.toSysex(DX7.fromTable(voices[0].voice).bytes, 1)
			: DX7.toBank(voices.map(v => v.voice), 1);
		download(new Blob([bytes], { type: 'application/octet-stream' }), name, 'syx');
	} catch (e) {
		alert(`Not exported: ${e.message}`);
	}
}

// ---- the performance: pick one, name it, import, export

function pickPerf(value, label) {
	perfs.keep(plain(state.root), state.root.name);
	state.begin(`performance: ${label}`);
	setTree(state, '', structuredClone(value));
	state.end();
}
{
	const select = document.getElementById('perf');
	const name = document.getElementById('perfname');
	const forget = document.getElementById('perfforget');
	const current = new Option('', 'current');
	const fill = () => select.replaceChildren(current, ...perfs.entries.map((e, i) => new Option(e.label, i)));
	const sync = () => {
		const i = perfs.find(state.root);
		current.hidden = i >= 0;
		current.textContent = perfs.label(state.root, state.root.name);
		select.value = i >= 0 ? i : 'current';
		forget.disabled = i < 0;
		forget.title = i < 0 ? 'Forgets a kept performance, once picked' : `Forget the kept performance ${perfs.entries[i].label}`;
		if (document.activeElement !== name) name.value = state.root.name ?? '';
	};
	select.addEventListener('change', () => {
		if (select.value === 'current') return;
		const e = perfs.entries[+select.value];
		pickPerf(e.value, e.label);
	});
	name.addEventListener('change', () => state.set('name', name.value.trim() || 'Untitled'));
	name.addEventListener('keydown', e => {
		if (e.key === 'Enter') name.blur();
		else if (e.key === 'Escape') { name.value = state.root.name ?? ''; name.blur(); }
	});
	forget.addEventListener('click', () => {
		const i = perfs.find(state.root);
		if (i >= 0) perfs.remove(i);
	});
	document.getElementById('perfimport').addEventListener('click', async () => {
		const picked = await pickFile('.json,application/json');
		const edit = picked && fromJSON(picked, 'performance');
		if (!edit) return;
		const e = perfs.add(edit, edit.name);
		pickPerf(e.value, e.label);
	});
	document.getElementById('perfexport').addEventListener('click', () =>
		saveFile('performance', { name: state.root.name, ...state.root }, state.root.name));
	document.getElementById('bankexport').addEventListener('click', () =>
		saveDX7(state.root.tg.map((tg, t) => ({ voice: tg.voice_data, what: `TG ${t + 1} (${tg.voice_data?.name ?? ''}) ` })), state.root.name));

	let queued = false;
	state.watch('*', () => {
		if (queued) return;
		queued = true;
		requestAnimationFrame(() => { queued = false; sync(); });
	});
	perfs.watch(() => { fill(); sync(); });
	fill();
	sync();
}

// ---- a TG: import, export (on its tab)

// a bank's name from its file's: "000005_mybank.syx" is mybank
const bankName = file => file.replace(/\.[^.]*$/, '').replace(/^\d+_/, '') || file;

async function importTG(t) {
	const picked = await pickFile('.json,.syx,application/json');
	if (!picked) return;
	const root = `tg.${t}`;
	if (!isJSON(picked.bytes)) {
		let got;
		try { got = DX7.read(picked.bytes); } catch (e) { return alert(`${picked.name}: ${e.message}.`); }
		if (got.voice) return pickVoice(banks, kept, state, `${root}.voice_data`, got.voice, `import: ${got.voice.name}`);
		// a bank: listed, and shown in this TG's selector to pick from
		const b = banks.add(bankName(picked.name), got.bank);
		tabs.get(`tg${t}`).element?.querySelector('.patch')?.dispatchEvent(new CustomEvent('bank', { detail: b }));
		return;
	}
	const tg = fromJSON(picked, 'tg');
	if (!tg) return;
	if (!tg.voice_data) tg.voice_data = structuredClone(state.get(`${root}.voice_data`));	// (none: this TG's kept)
	kept.keep(state.get(`${root}.voice_data`), state.get(`${root}.voice_data.name`), banks.voices());
	state.begin(`import: TG ${t + 1}, ${tg.voice_data?.name ?? ''}`);
	setTree(state, root, tg);
	state.end();
}
// unison: every TG a copy of this one, detuned evenly across the range,
// at random (the
// performance before is kept, and it is one undo step)
const UnisonCents = 12;
function unisonFrom(t) {
	const name = state.get(`tg.${t}.voice_data.name`) ?? 'its voice';
	if (!confirm(`Unison: every TG (1 to ${TGs}) becomes a copy of TG ${t + 1} (${name}), detuned evenly across -${UnisonCents} to +${UnisonCents} cents, in a random order.\n\nThe other TGs' settings and voices are replaced. The performance as it is now is kept in the performance list, and Undo puts it back.`)) return;
	perfs.keep(plain(state.root), state.root.name);
	const copies = unison(plain(state.get(`tg.${t}`)), TGs, UnisonCents);
	state.begin(`unison: TG ${t + 1}, ${name}`);
	copies.forEach((tg, u) => setTree(state, `tg.${u}`, tg));
	state.end();
}
function tgBar(t) {
	const bar = document.createElement('div');
	bar.className = 'tgbar';
	const title = document.createElement('span');
	title.className = 'title';
	title.textContent = layout.tg.title.replace('{tgn}', t + 1);
	const button = (text, hint, fn) => {
		const b = Object.assign(document.createElement('button'), { textContent: text, title: hint });
		b.addEventListener('click', fn);
		return b;
	};
	const name = () => state.get(`tg.${t}.voice_data.name`) ?? 'voice';
	bar.append(title,
		button('Import…', 'A TG file (JSON): its settings and voice, in place of this TG\'s; or a DX7 file (.syx): a voice, into this TG, or a bank, into the bank list', () => importTG(t)),
		button('Export TG…', 'This TG\'s settings and voice, as a TG file (JSON)', () =>
			saveFile('tg', state.get(`tg.${t}`), `${name()} (TG ${t + 1})`)),
		button('Export voice…', 'This TG\'s voice, as a DX7 single voice dump (.syx)', () =>
			saveDX7([{ voice: state.get(`tg.${t}.voice_data`), what: '' }], name())),
		button('Unison…', `Every TG a copy of this one, detuned evenly across -${UnisonCents} to +${UnisonCents} cents, in a random order (asks first)`, () => unisonFrom(t)));
	return bar;
}

// ---- the tabs

// the layout's widgets: the patch selector, and the algorithm's diagram
const widgets = {
	patch: (item, root) => patchSelector(banks, kept, state, root),
	algorithm: (item, root, control) => algorithmWidget(engine, control, state, root),
};

const page = document.getElementById('page');
const nav = document.getElementById('tabs');
const tabs = new Map();		// id -> { label, element (made when first shown), make }
const session = { mute: new Set(), solo: new Set() };
let shown = null;
let played = 0;			// the TG whose channel the keyboard plays

// the PC keyboard: on the channel of the TG shown (alone if it has none)
const keysLabel = document.getElementById('keys');
const target = () => {
	const ch = state.get(`tg.${played}.channel`);
	return typeof ch === 'number' ? { channel: ch } : ch === 'omni' ? { channel: 1 } : { tg: played };
};
function showKeys() {
	const to = target();
	keysLabel.textContent = `${keys.label()} · ${to.tg !== undefined ? `TG ${played + 1} alone` : `channel ${to.channel}`}`;
}
// what is played with the notes: the master volume, the mod wheel and the
// pitch bend (a state of their own, not the edit's: no undo, not saved but
// the volume); the bend springs back when let go
const keptVolume = Number(localStorage.getItem(VolumeStore) ?? 127);
const play = createState({ volume: Number.isFinite(keptVolume) ? Math.max(0, Math.min(127, keptVolume)) : 127, mod_wheel: 0, bend: 0 }, { limit: 0 });
const Bend = 8192;			// (a bend of 100%: midi.lua's 14 bits less 0x2000)
const toBend = v => Math.round(v < 0 ? v * Bend / 100 : v * (Bend - 1) / 100);
play.watch('volume', v => { sound.volume(v); try { localStorage.setItem(VolumeStore, String(v)); } catch { /* (the edit's save says so) */ } });
play.watch('mod_wheel', v => sound.control(target(), 'mod_wheel', v));
play.watch('bend', v => sound.control(target(), 'pitch_bend', toBend(v)));
sound.volume(play.get('volume'));
{
	const box = document.getElementById('play');
	const percent = v => (v > 0 ? '+' : '') + v + '%';
	const bend = slider({ label: 'Bend', min: -100, max: 100, default: 0, format: percent,
		hint: 'The pitch bend, back to the middle when let go (Shift+Left, Shift+Right, held); its range is the TG\'s pitch bend range' }, play, 'bend');
	const back = () => { if (play.get('bend') !== 0) play.set('bend', 0); };
	bend.addEventListener('pointerup', back);
	bend.addEventListener('lostpointercapture', back);
	box.append(
		slider({ label: 'Volume', min: 0, max: 127, default: 127,
			hint: 'The master volume, as the Pi\'s (the gain is its square: 64 is -12 dB); this browser keeps it' }, play, 'volume'),
		slider({ label: 'Mod', min: 0, max: 127, default: 0, hint: 'The mod wheel (Shift+Down, Shift+Up)' }, play, 'mod_wheel'),
		bend);
}
const keys = pcKeyboard({
	down: (note, velocity) => { audio.resume(); sound.noteOn(target(), note, velocity); },
	up: note => sound.noteOff({}, note),
	changed: showKeys,
	sustain: on => sound.control(target(), 'sustain', on ? 1 : 0),
	bend: d => play.set('bend', 100 * d),
	mod: d => play.set('mod_wheel', Math.max(0, Math.min(127, play.get('mod_wheel') + 16 * d))),
});
// panic: the controllers at rest, as the engine has them
function panic() {
	keys.releaseAll();
	sound.panic();
	play.set('mod_wheel', 0);
	play.set('bend', 0);
}
state.watch('*', (v, path) => { if (/^tg\.\d+\.channel$/.test(path)) showKeys(); });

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
	if (id.startsWith('tg')) played = +id.slice(2);
	showKeys();
}

function mutesolo() {
	for (let t = 0; t < TGs; t++) {
		const label = tabs.get(`tg${t}`).label;
		const silent = session.mute.has(t) || (session.solo.size > 0 && !session.solo.has(t));
		label.classList.toggle('silent', silent);
		label.querySelector('.m').classList.toggle('lit', session.mute.has(t));
		label.querySelector('.s').classList.toggle('lit', session.solo.has(t));
	}
	sound.silence([...Array(TGs).keys()].filter(t => session.mute.has(t) || (session.solo.size > 0 && !session.solo.has(t))));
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
	addTab(`tg${t}`, () => {
		const wrap = document.createElement('section');
		wrap.className = 'tabwrap';
		wrap.append(tgBar(t), renderTab(layout.tg, schema, state, { tg: t, tgn: t + 1 }, widgets));
		return wrap;
	}, label);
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
	return m ? `tg${m[1]}` : path === 'name' ? shown : 'perf';	// (the name: in the header)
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
	if (e.key === 'Escape' && !e.ctrlKey && !e.altKey && !e.metaKey) { panic(); return; }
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
	if (!confirm('Go back to the demo performance? The edit, its undo history, and the kept voices and performances are lost.')) return;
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
window.editor = { state, schema, show, session, kept, perfs, banks, sound, audio, keys, play };
