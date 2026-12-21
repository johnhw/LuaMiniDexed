// The editor: the whole of it. A tab for each TG, one for the
// performance (its settings and the effects), on one state, and Help
// (help.html, made from docs/patch_editor.md by tools/md2html.py): undo and redo
// cover every tab, and go to the tab of what they change. The edit is kept
// in the browser (local storage), so a reload loses nothing; Reset goes
// back to the demo performance (demo/performance.json: E.PIANO 1 in unison on
// every TG, no effects).
//
// Nothing picked over is lost (library.js): a voice a pick or an import
// replaces is kept, and listed with the banks' voices; the performance
// another replaces is kept, and listed with the demo and those imported.
// The header picks and names the performance, and imports and exports it
// (a JSON performance file, notes/patch_editor_plan.md section 5; files.js), and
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
// the pitch bend (it springs back), from the keyboard too. MIDI in (Web
// MIDI: midiin.js) and a MIDI file (player.js) play by their channel, or
// every channel to the TG shown (midi.js plays the messages). Esc: every
// note off, the controllers at rest, the file stopped.
//
//   Alt+1 .. Alt+8   a TG's tab; Alt+0: the performance's
//   Ctrl+Z, Ctrl+Shift+Z or Ctrl+Y   undo, redo

import createEngine from '../engine.mjs';
import { completeSchema } from './schema.js';
import { createState } from './state.js';
import { renderTab } from './ui/render.js';
import { algorithmWidget } from './ui/algorithm.js';
import { patchSelector, pickVoice } from './ui/patch.js';
import { createBanks, createList, pasteInto, setTree, unison } from './library.js';
import { dx7 } from './dx7.js';
import { perfFiles } from './perffile.js';
import { pickFile, isJSON, bankName, fileIO } from './files.js';
import { startAudio } from './audio.js';
import { createSound } from './sound.js';
import { pcKeyboard } from './keys.js';
import { slider } from './ui/slider.js';
import { play as playMidi, readMidiFile } from './midi.js';
import { createMidiIn } from './midiin.js';
import { piProtocol } from './topi.js';
import { createPlayer } from './player.js';
import { clamp, plain } from './util.js';

const Store = 'minidexed-editor';	// local storage: { version, edit, kept, perfs, banks }
const VolumeStore = 'minidexed-editor-volume';	// the master volume (the page's, not the edit's)
const ToPiStore = 'minidexed-editor-topi';	// The Pi over MIDI: the MIDI out, saved or not, where a script is kept
const MidiStore = 'minidexed-editor-midi';	// MIDI in on, where MIDI goes, the loop (the page's)
const StoreVersion = 1;
const TGs = 8;

// start-up: the engine and the files fetched at once; how long each part
// took goes to the console (console.info if the start was slow)
const startup = { begun: Math.round(performance.now()) };
const mark = name => { startup[name] = Math.round(performance.now()); };
const fetched = (url, as) => fetch(url).then(r => {
	if (!r.ok) throw new Error(`${url}: ${r.status} ${r.statusText}`);
	return r[as]();
});
const [engine, rawSchema, layout, rom, demoText] = await Promise.all([
	createEngine(), fetched('schema.json', 'json'), fetched('layout.json', 'json'),
	fetched('demo/rom.json', 'json'), fetched('demo/performance.json', 'text')]);
mark('loaded');
if (!engine._ed_init(48000, TGs, 16, 0)) throw new Error('the engine did not start');
const schema = completeSchema(rawSchema, engine);
const scratch = engine._malloc(16);
const Pi = piProtocol(rawSchema.sysex);	// the Pi's upload protocol (scripts.lua)
const DX7 = dx7(schema, { tx81zFreq: ext => { engine.HEAPU8.set(ext, scratch); return engine._ed_tx81z_freq(scratch); } });

// the editor's files (perffile.js): read as the Pi reads them
const files = perfFiles(schema, DX7, { tgs: TGs });
function stored() {
	try {
		const s = JSON.parse(localStorage.getItem(Store));
		return s?.version === StoreVersion ? s : null;
	} catch { return null; }
}

const saved = stored();
const demo = files.read(demoText, 'performance').value;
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

mark('ready');
const audio = startAudio({ tgs: TGs });
mark('audio');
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
	let failed = false;		// (no sound at all: the button says why, and stays so)
	const shown = () => {
		if (failed) return;
		const on = audio.context.state === 'running';
		button.textContent = on ? 'Sound on' : 'Sound off';
		button.classList.toggle('on', on);
	};
	audio.context.addEventListener('statechange', shown);
	button.addEventListener('click', () => (audio.context.state === 'running' ? audio.context.suspend() : audio.context.resume()));
	// A browser starts the sound only after a click or a key in the page: the
	// first anywhere starts it (the Sound button's own click toggles it as
	// before), and once it has started, turning it off is left to the button
	const gestures = ['pointerdown', 'pointerup', 'keydown'];
	const first = e => { if (!e.target.closest?.('#sound')) audio.resume(); };
	const stop = () => {
		for (const g of gestures) document.removeEventListener(g, first, true);
		audio.context.removeEventListener('statechange', done);
	};
	const done = () => { if (audio.context.state === 'running') stop(); };
	for (const g of gestures) document.addEventListener(g, first, true);
	audio.context.addEventListener('statechange', done);
	audio.started.catch(e => {
		failed = true;
		stop();
		Object.assign(button, { textContent: 'No sound', disabled: true, title: e.message });
	});
	shown();
	document.getElementById('panic').addEventListener('click', () => panic());
}

const { fromJSON, saveFile, saveDX7 } = fileIO(files, DX7);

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
	name.maxLength = Pi.MaxName;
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
	const voice = `${root}.voice_data`;
	if (tg.voice_data) kept.keep(state.get(voice), state.get(`${voice}.name`), banks.voices());	// (replaced: kept)
	else tg.voice_data = structuredClone(state.get(voice));	// (none: this TG's kept)
	state.begin(`import: TG ${t + 1}, ${tg.voice_data?.name ?? ''}`);
	setTree(state, root, tg);
	state.end();
}
// unison: every TG a copy of this one, detuned evenly across the range,
// at random (the
// performance before is kept, and it is one undo step)
const UnisonCents = 7;
function unisonFrom(t) {
	const name = state.get(`tg.${t}.voice_data.name`) ?? 'its voice';
	if (!confirm(`Unison: every TG (1 to ${TGs}) becomes a copy of TG ${t + 1} (${name}), detuned evenly across -${UnisonCents} to +${UnisonCents} cents, in a random order.\n\nThe other TGs' settings and voices are replaced. The performance as it is now is kept in the performance list, and Undo puts it back.`)) return;
	perfs.keep(plain(state.root), state.root.name);
	const copies = unison(plain(state.get(`tg.${t}`)), TGs, UnisonCents);
	state.begin(`unison: TG ${t + 1}, ${name}`);
	copies.forEach((tg, u) => setTree(state, `tg.${u}`, tg));
	state.end();
}
// copy and paste: a TG, settings and voice, kept here and put on the
// clipboard as a TG file's JSON (so it pastes into another tab, or as
// text); a paste replaces a TG with it, keeping that TG's MIDI channel,
// as one undo step (the voice it replaces is kept, as an import's)
let copied = null;
const say = text => { status.textContent = text; };
function copyTG(t) {
	copied = plain(state.get(`tg.${t}`));
	say(`TG ${t + 1} copied (${copied.voice_data?.name ?? 'its voice'})`);
	return files.text('tg', copied);
}
// what a paste pastes: the TG file on the clipboard, if it holds one (what
// is not valid in it said, as an import says it), else the TG copied here:
// { tg, warnings }, or null (nothing)
function pasteFrom(text) {
	if (text && /^\s*\{/.test(text)) {
		try {
			const got = files.read(text, 'tg');
			return { tg: got.value, warnings: got.warnings };
		} catch { /* not a TG file */ }
	}
	return copied && { tg: copied, warnings: [] };
}
function pasteTG(t, from) {
	if (!from) { say('Nothing copied: Copy a TG first'); return; }
	const root = `tg.${t}`;
	const now = pasteInto(from.tg, plain(state.get(root)));
	if (from.tg.voice_data) kept.keep(state.get(`${root}.voice_data`), state.get(`${root}.voice_data.name`), banks.voices());
	state.begin(`paste: TG ${t + 1}, ${now.voice_data?.name ?? ''}`);
	setTree(state, root, now);
	state.end();
	if (from.warnings.length) say(`Pasted; not valid here, the default used: ${from.warnings.join(', ')}`);
}
// the clipboard (copied in another browser tab, say; the browser may ask),
// as Ctrl+V has it
async function pasteButton(t) {
	let text = null;
	try { text = await navigator.clipboard.readText(); } catch { /* not allowed: the copy here */ }
	pasteTG(t, pasteFrom(text));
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
		button('Unison…', `Every TG a copy of this one, detuned evenly across -${UnisonCents} to +${UnisonCents} cents, in a random order (asks first)`, () => unisonFrom(t)),
		button('Copy', 'This TG, its settings and voice, to paste into another (Ctrl+C)', () => {
			const text = copyTG(t);
			navigator.clipboard?.writeText(text).catch(() => {});
		}),
		button('Paste', 'The TG copied, in place of this one\'s settings and voice; this TG keeps its MIDI channel (Ctrl+V; Undo puts it back)', () => pasteButton(t)));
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
const play = createState({ volume: Number.isFinite(keptVolume) ? clamp(keptVolume, 0, 127) : 127, mod_wheel: 0, bend: 0 }, { limit: 0 });
const Bend = 8192;			// (a bend of 100%: midi.lua's 14 bits less 0x2000)
const toBend = v => Math.round(v < 0 ? v * Bend / 100 : v * (Bend - 1) / 100);
play.watch('volume', v => { sound.volume(v); try { localStorage.setItem(VolumeStore, String(v)); } catch { /* (the edit's save says so) */ } });
play.watch('mod_wheel', v => sound.control(target(), 'mod_wheel', v));
play.watch('bend', v => sound.control(target(), 'pitch_bend', toBend(v)));
sound.volume(play.get('volume'));
{
	const box = document.getElementById('play');
	const percent = v => (v > 0 ? '+' : '') + v + '%';
	const bend = slider({ label: 'Bend', min: -100, max: 100, default: 0, format: percent, target: 'pitch_bend',
		hint: 'The pitch bend, back to the middle when let go (Shift+Left, Shift+Right, held); its range is the TG\'s pitch bend range' }, play, 'bend');
	const back = () => { if (play.get('bend') !== 0) play.set('bend', 0); };
	bend.addEventListener('pointerup', back);
	bend.addEventListener('lostpointercapture', back);
	box.append(
		slider({ label: 'Volume', min: 0, max: 127, default: 127, target: 'master_volume',
			hint: 'The master volume, as the Pi\'s (the gain is its square: 64 is -12 dB); this browser keeps it' }, play, 'volume'),
		slider({ label: 'Mod', min: 0, max: 127, default: 0, target: 'mod_wheel', hint: 'The mod wheel (Shift+Down, Shift+Up)' }, play, 'mod_wheel'),
		bend);
}
const keys = pcKeyboard({
	down: (note, velocity) => sound.noteOn(target(), note, velocity),
	up: note => sound.noteOff({}, note),
	changed: showKeys,
	sustain: on => sound.control(target(), 'sustain', on ? 1 : 0),
	bend: d => play.set('bend', 100 * d),
	mod: d => play.set('mod_wheel', clamp(play.get('mod_wheel') + 16 * d, 0, 127)),
	panic: () => panic(),
});
// panic: the controllers at rest, as the engine has them, and the file stopped
function panic() {
	player.stop();
	keys.releaseAll();
	sound.panic();
	play.set('mod_wheel', 0);
	play.set('bend', 0);
}
state.watch('*', (v, path) => { if (/^tg\.\d+\.channel$/.test(path)) showKeys(); });

// ---- MIDI in and the MIDI file: by their channel, as the Pi plays them,
// or every channel to where the PC keyboard plays (the TG shown). Each
// channel of each is a source of its own (sound.js): "midi:3", "file:3".

const midiPrefs = (() => {
	try { return { on: false, route: 'channel', loop: false, ...JSON.parse(localStorage.getItem(MidiStore)) }; }
	catch { return { on: false, route: 'channel', loop: false }; }
})();
const keepMidiPrefs = () => { try { localStorage.setItem(MidiStore, JSON.stringify(midiPrefs)); } catch { /* (not kept) */ } };
const routeTo = kind => ch => ({ ...(midiPrefs.route === 'shown' ? target() : { channel: ch }), source: `${kind}:${ch}` });
const player = createPlayer({
	send: data => playMidi(sound, data, routeTo('file')),
	at: audio.at, cancel: audio.cancel, release: () => sound.release('file:'),
	now: () => audio.context.currentTime,
	onChange: () => showPlayer(),
});
player.loop = midiPrefs.loop;
const midiIn = createMidiIn({
	onMessage: data => {
		const what = playMidi(sound, data, routeTo('midi'));
		if (what === 'note') seen();
	},
	onChange: () => showMidiIn(),
});
const midiButton = document.getElementById('midiin');
let seenTimer = null;
function seen() {
	midiButton.classList.add('seen');
	clearTimeout(seenTimer);
	seenTimer = setTimeout(() => midiButton.classList.remove('seen'), 120);
}
function showMidiIn() {
	const m = midiIn;
	const n = m.inputs.length;
	midiButton.textContent = { off: 'MIDI in: off', asking: 'MIDI in…', unsupported: 'No MIDI in', denied: 'MIDI in: refused',
		on: n ? `MIDI in: ${n} input${n > 1 ? 's' : ''}` : 'MIDI in: no inputs' }[m.state];
	midiButton.classList.toggle('on', m.state === 'on');
	midiButton.disabled = m.state === 'unsupported';
	midiButton.title = m.state === 'unsupported' ? 'This browser has no Web MIDI (Chrome, Edge and Firefox have it)'
		: m.state === 'denied' ? `The browser refused MIDI (${m.error}). Click to ask again.`
		: m.state === 'on' ? `Playing from: ${m.inputs.join(', ') || 'no inputs yet (plug one in)'}. Click to stop.`
		: 'Play from the computer\'s MIDI devices (every input; the browser asks first)';
}
midiButton.addEventListener('click', () => {
	if (midiIn.state === 'on') { midiIn.disable(); sound.release('midi:'); midiPrefs.on = false; }
	else { midiIn.enable(); midiPrefs.on = true; }
	keepMidiPrefs();
});
{
	const route = document.getElementById('midiroute');
	route.value = midiPrefs.route;
	route.addEventListener('change', () => {
		sound.release('midi:');
		sound.release('file:');
		midiPrefs.route = route.value;
		keepMidiPrefs();
	});
}
const playButton = document.getElementById('midiplay'), loopButton = document.getElementById('midiloop');
const fileName = document.getElementById('midiname'), fileTime = document.getElementById('miditime');
const clock = s => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, '0')}`;
function showPlayer() {
	const f = player.file;
	fileName.textContent = f ? f.label : '';
	fileName.title = f ? `${f.label}: type ${f.format}, ${f.tracks} track${f.tracks > 1 ? 's' : ''}, ${f.events.length} messages` : '';
	playButton.disabled = !f;
	playButton.textContent = player.playing ? 'Stop' : 'Play';
	playButton.classList.toggle('on', player.playing);
	loopButton.classList.toggle('on', player.loop);
	fileTime.textContent = f ? `${clock(player.position())} / ${clock(f.duration)}` : '';
}
(function tickTime() {
	if (player.playing) fileTime.textContent = `${clock(player.position())} / ${clock(player.file.duration)}`;
	requestAnimationFrame(tickTime);
})();
document.getElementById('midifile').addEventListener('click', async () => {
	const picked = await pickFile('.mid,.midi,.smf,audio/midi,audio/x-midi');
	if (!picked) return;
	let f;
	try { f = readMidiFile(picked.bytes); } catch (e) { return alert(`${picked.name}: ${e.message}.`); }
	if (!f.events.length) return alert(`${picked.name}: no notes or controllers to play.`);
	f.label = picked.name.replace(/\.(mid|midi|smf)$/i, '');
	player.load(f);
});
playButton.addEventListener('click', async () => {
	if (player.playing) return player.stop();
	try { await audio.started; } catch { return; }	// (no sound: the Sound button says why)
	player.play();
});
loopButton.addEventListener('click', () => {
	player.loop = midiPrefs.loop = !player.loop;
	keepMidiPrefs();
	showPlayer();
});
showMidiIn();
showPlayer();
if (midiPrefs.on) midiIn.enable();

// ---- The Pi over MIDI (topi.js), from a dialog: the performance sent
// or got, a script sent

{
	const dialog = document.getElementById('topidialog');
	const out = document.getElementById('topiout'), store = document.getElementById('topistore');
	const send = document.getElementById('topisend'), get = document.getElementById('topiget');
	const script = document.getElementById('topiscript'), keepIn = document.getElementById('topikeep');
	const close = document.getElementById('topiclose');
	const status = document.getElementById('topistatus');
	const sender = createSender();
	const Prefs = { output: '', store: false, keep: '' };
	const prefs = (() => {
		try { return { ...Prefs, ...JSON.parse(localStorage.getItem(ToPiStore)) }; }
		catch { return { ...Prefs }; }
	})();
	const keep = () => { try { localStorage.setItem(ToPiStore, JSON.stringify(prefs)); } catch { /* (not kept) */ } };
	let opened = false, sending = false;
	const say = (text, bad = false) => { status.textContent = text; status.classList.toggle('bad', bad); };
	function fill() {
		const names = sender.outputs;
		out.replaceChildren(...names.map(n => new Option(n, n)));
		if (names.includes(prefs.output)) out.value = prefs.output;
		else if (names.length) out.value = names.find(n => /minidexed|pi\b/i.test(n)) ?? names[0];
		send.disabled = get.disabled = script.disabled = sending || !opened || !names.length;
		out.disabled = store.disabled = keepIn.disabled = sending;
		close.disabled = sending;
		if (opened && !names.length && !sending) say('No MIDI outputs: connect the Pi (or its MIDI interface), and it is listed here.', true);
	}
	sender.onChange = fill;
	store.checked = prefs.store;
	keepIn.value = prefs.keep;
	store.addEventListener('change', () => { prefs.store = store.checked; keep(); });
	keepIn.addEventListener('change', () => { prefs.keep = keepIn.value; keep(); });
	out.addEventListener('change', () => { prefs.output = out.value; keep(); });
	document.getElementById('topi').addEventListener('click', async () => {
		dialog.showModal();
		say('');
		fill();
		if (opened) return;
		say('Asking the browser for MIDI…');
		try {
			await sender.open();
			opened = true;
			say('');
		} catch (e) {
			say(`No MIDI: ${e.message}.`, true);
		}
		fill();
	});
	close.addEventListener('click', () => dialog.close());
	dialog.addEventListener('cancel', e => { if (sending) e.preventDefault(); });
	// does work(), the dialog held meanwhile
	async function busy(work) {
		prefs.output = out.value;
		keep();
		sending = true;
		fill();
		try {
			await work();
		} finally {
			sending = false;
			fill();
		}
	}
	send.addEventListener('click', () => busy(async () => {
		const name = Pi.piName(state.root.name);
		const text = files.text('performance', { name: state.root.name, ...state.root });
		const size = new TextEncoder().encode(text).length;
		if (size > Pi.MaxPerformance) return say(`Not sent: the performance is too big (${Math.ceil(size / 1024)} KB; the Pi takes up to ${Pi.MaxPerformance / 1024} KB).`, true);
		const msgs = Pi.perfMessages(text, name, store.checked);
		say('Sending…');
		try {
			await sender.send(out.value, msgs, (done, total) => say(`Sending… ${Math.round(100 * done / total)}%`));
			say(`Sent: “${name}” is playing on the Pi${store.checked ? ', and is saved there as a new performance' : ''}.`);
		} catch (e) {
			if (e.status === Pi.Status.store_failed) say(`“${name}” is playing on the Pi, but is not saved: ${e.message}.`, true);
			else say(`Not sent: ${e.message}.`, true);
		}
	}));
	get.addEventListener('click', () => busy(async () => {
		say('Getting…');
		let text;
		try {
			for (let tries = 0; ; tries++) {
				try {
					text = await sender.fetch(out.value, (done, total) => say(`Getting… ${Math.round(100 * done / total)}%`));
					break;
				} catch (e) {
					if (e.status !== Pi.Status.busy || tries >= 10) throw e;
					await new Promise(r => setTimeout(r, 500));	// (loading one: it is soon done)
				}
			}
		} catch (e) {
			return say(`Not got: ${e.message}.`, true);
		}
		let got;
		try {
			got = files.read(text, 'performance');
		} catch (e) {
			return say(`Not got: the Pi's performance is ${e.message}.`, true);
		}
		const e = perfs.add(got.value, got.value.name);
		pickPerf(e.value, e.label);
		say(`Got “${got.value.name}” from the Pi${got.warnings.length ? ` (not valid here, the default used: ${got.warnings.join(', ')})` : ''}.`, got.warnings.length > 0);
	}));
	script.addEventListener('click', async () => {
		const picked = await pickFile('.lua');
		if (!picked) return;
		const name = Pi.scriptName(picked.name);
		if (!name) return say(`Not sent: ${picked.name} is not a name the Pi takes for a script (letters, digits, _ and -, up to ${Pi.MaxScriptName}, then .lua).`, true);
		if (picked.bytes.length > Pi.MaxScript) return say(`Not sent: ${picked.name} is too big (the Pi takes up to ${Pi.MaxScript / 1024} KB).`, true);
		const where = keepIn.value;
		await busy(async () => {
			say('Sending…');
			try {
				await sender.send(out.value, Pi.scriptMessages(picked.bytes, name, where),
					(done, total) => say(`Sending… ${Math.round(100 * done / total)}%`));
				say(`Sent: the script “${name}” is loaded on the Pi${where === 'scripts' ? ', and kept in lua/scripts (loaded at every start)'
					: where === 'library' ? ', and kept in lua/library (for the performances whose Scripts name it)' : ''}.`);
			} catch (e) {
				if (e.status === Pi.Status.store_failed) say(`The script “${name}” is loaded on the Pi, but is not kept: the Pi could not write it on its card.`, true);
				else say(`Not sent: ${e.message}.`, true);
			}
		});
	});
}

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
// Help: help.html, made from docs/patch_editor.md (tools/md2html.py)
{
	const label = document.createElement('div');
	label.className = 'tablabel perf help';
	label.setAttribute('role', 'tab');
	label.tabIndex = 0;
	label.textContent = 'Help';
	label.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); show('help'); } });
	addTab('help', () => {
		const article = document.createElement('article');
		article.className = 'help';
		fetch('help.html')
			.then(r => { if (!r.ok) throw new Error(`${r.status} ${r.statusText}`); return r.text(); })
			.then(text => { article.innerHTML = text; })
			.catch(e => { article.textContent = `The help could not be loaded (help.html: ${e.message}).`; });
		// a link within the help scrolls to its heading, leaving the page's address alone
		article.addEventListener('click', e => {
			const a = e.target.closest('a[href^="#"]');
			if (!a) return;
			e.preventDefault();
			article.querySelector(`[id="${CSS.escape(a.getAttribute('href').slice(1))}"]`)?.scrollIntoView({ block: 'start' });
		});
		return article;
	}, label);
}
mutesolo();
show('tg0');
mark('shown');
requestAnimationFrame(() => setTimeout(() => {
	mark('painted');
	const took = startup.painted - startup.begun;
	const parts = `module and imports ${startup.begun} ms, engine and files ${startup.loaded - startup.begun} ms, set up ${startup.ready - startup.loaded} ms, AudioContext ${startup.audio - startup.ready} ms, the page and its first tab ${startup.shown - startup.audio} ms, to paint ${startup.painted - startup.shown} ms`;
	(startup.painted > 800 ? console.info : console.debug)(`editor: shown ${startup.painted} ms after the page started: ${parts}`);
}));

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
	if ((e.ctrlKey || e.metaKey) && k === 'z') { e.preventDefault(); reveal(e.shiftKey ? state.redo() : state.undo()); }
	else if ((e.ctrlKey || e.metaKey) && k === 'y') { e.preventDefault(); reveal(state.redo()); }
	else if (e.altKey && /^Digit[0-9]$/.test(e.code)) {
		const n = +e.code.slice(5);
		if (n === 0) show('perf');
		else if (n <= TGs) show(`tg${n - 1}`);
		e.preventDefault();
	}
});

// Ctrl+C and Ctrl+V on a TG's tab copy and paste the TG, unless text is
// selected or a text box has the focus (then they are the text's)
const tgShown = () => (/^tg(\d+)$/.exec(shown ?? '') ?? [])[1];
const textFocus = e => e.target instanceof Element && !!e.target.closest('input, textarea, select, [contenteditable=""], [contenteditable="true"]');
document.addEventListener('copy', e => {
	const t = tgShown();
	if (t === undefined || textFocus(e) || String(document.getSelection() ?? '') !== '') return;
	e.clipboardData.setData('text/plain', copyTG(+t));
	e.preventDefault();
});
document.addEventListener('paste', e => {
	const t = tgShown();
	if (t === undefined || textFocus(e)) return;
	e.preventDefault();
	pasteTG(+t, pasteFrom(e.clipboardData.getData('text/plain')));
});

document.getElementById('reset').addEventListener('click', async () => {
	if (!confirm('Go back to the demo performance? The edit, its undo history, and the kept voices and performances are lost.')) return;
	clearTimeout(saving);
	localStorage.removeItem(Store);
	location.reload();
});
// the look: Plain (theme.css, ''), or a theme in css/themes.css, kept; DOS
// until one is picked (index.html's head sets it first, so the page does not
// show Plain for a moment)
const ThemeStore = 'minidexed-editor-theme', DefaultTheme = 'dos';
const theme = document.getElementById('theme');
const setTheme = (name, keep) => {
	if (![...theme.options].some(o => o.value === name)) name = DefaultTheme;
	theme.value = name;
	document.documentElement.dataset.theme = name;
	if (keep) localStorage.setItem(ThemeStore, name);
};
setTheme(localStorage.getItem(ThemeStore) ?? DefaultTheme);
theme.addEventListener('change', () => setTheme(theme.value, true));
// the layout of a TG's tab: Standard, or Wide (css/layout.css), kept
const LayoutStore = 'minidexed-editor-layout';
const layoutPick = document.getElementById('layout');
const setLayout = name => {
	if (![...layoutPick.options].some(o => o.value === name)) name = '';
	layoutPick.value = name;
	if (name) document.documentElement.dataset.layout = name; else delete document.documentElement.dataset.layout;
	if (name) localStorage.setItem(LayoutStore, name); else localStorage.removeItem(LayoutStore);
};
setLayout(localStorage.getItem(LayoutStore) ?? '');
layoutPick.addEventListener('change', () => setLayout(layoutPick.value));
refresh();
window.editor = { state, schema, show, session, kept, perfs, banks, sound, audio, keys, play, player, midiIn };
