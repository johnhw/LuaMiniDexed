// The editor: the whole of it. A tab for each TG, one for the
// performance (its settings and the effects), on one state, and Help
// (help.html, made from docs/patch_editor.md by tools/md2html.py): undo and redo
// cover every tab, and go to the tab of what they change. The edit is kept
// in the browser (saving.js), so a reload loses nothing; Reset goes
// back to the demo performance (demo/performance.json: E.PIANO 1 in unison on
// every TG, no effects).
//
// Nothing picked over is lost (library.js): a voice a pick or an import
// replaces is kept, and listed with the banks' voices; the performance
// another replaces is kept, and listed with the demo and those imported.
// The header picks and names the performance, and imports and exports it
// (a JSON performance file, docs/editor_format.md; files.js), and
// puts a DX7 bank together (ui/bankdialog.js). Each TG's tab imports a JSON TG
// file (its settings and voice) or a DX7 file (a voice, into the TG; a
// bank, into the bank list), and exports the TG (JSON) or its voice (a
// DX7 single voice dump). A DX7 file has only what a DX7 has: an export
// that leaves something out says what, and asks first. The kept lists and the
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
import { createState, scope } from './state.js';
import { renderTab } from './ui/render.js';
import { patchSelector, pickVoice } from './ui/patch.js';
import { changeSynth, createBanks, createList, pasteInto, setTree, unison } from './library.js';
import { createCores } from './core/core.js';
import { perfFiles } from './perffile.js';
import { pickFile, isJSON, bankName, fileIO } from './files.js';
import { dropZone, kindOf } from './drop.js';
import { startAudio } from './audio.js';
import { createSound } from './sound.js';
import { pcKeyboard } from './keys.js';
import { luaName } from './names.js';
import { endRun, slider } from './ui/slider.js';
import { piProtocol } from './topi.js';
import { midiHeader } from './ui/midiheader.js';
import { piDialog } from './ui/topidialog.js';
import { libraryDialog } from './ui/librarydialog.js';
import { createMeter } from './loudness.js';
import { checked, keeper } from './saving.js';
import { createBank } from './bank.js';
import { bankDialog } from './ui/bankdialog.js';
import { clamp, coalesce, equal, plain, prefs } from './util.js';

const Store = 'minidexed-editor';	// local storage: { version, edit, kept, perfs, banks, making, synths }
const StoreVersion = 1;
// the page's own (not the edit's), kept by the browser: the master volume,
// the theme (index.html's head reads it first, and has the default) and the
// layout, once one is picked (until then each visit has the window's)
const pagePrefs = prefs('minidexed-editor-page', { volume: 127, theme: document.documentElement.dataset.theme });
// the layout a window gets, the first whose query it matches, else Standard:
// Phone where Standard has room for one column of groups, or on a phone held
// sideways; Wide where all of it fits (css/layout.css)
const LayoutFor = [
	['phone', '(max-width: 600px), (pointer: coarse) and (max-height: 500px)'],
	['wide', '(min-width: 2420px)'],
];
const windowLayout = () => LayoutFor.find(([, query]) => matchMedia(query).matches)?.[0] ?? '';
const TGs = 8;

// what the browser keeps. Reset comes before all that could fail, as it is the way out if what was kept does
const unsaved = document.getElementById('unsaved');
const keeping = keeper({ key: Store, version: StoreVersion, contents: () => ({ edit: state.root, kept, perfs, banks, making,
		synths: { ...saved.synths, ...Object.fromEntries([...lists].filter(([c]) => c !== DX7).map(([c, l]) => [c.Name, l.kept])) } }),
	open: () => state.open(), tell: text => alert(text),
	show: why => { unsaved.hidden = !why; unsaved.textContent = why ? 'Not saved' : ''; unsaved.title = why ?? ''; } });
document.getElementById('reset').addEventListener('click', () => {
	if (!confirm('Go back to the demo performance? The edit, its undo history, the kept voices and performances, and the bank being made are lost.')) return;
	keeping.stop();
	try { for (const key of [Store, `${Store}-damaged`]) localStorage.removeItem(key); } catch { /* (nothing was kept) */ }
	location.reload();
});

// start-up: the engine and the files fetched at once; how long each part
// took goes to the console (console.info if the start was slow)
const startup = { begun: Math.round(performance.now()) };
const mark = name => { startup[name] = Math.round(performance.now()); };
const fetched = (url, as) => fetch(url).then(r => {
	if (!r.ok) throw new Error(`${url}: ${r.status} ${r.statusText}`);
	return r[as]();
});
const [engine, rawSchema, layout, rom, demoText, showcase] = await Promise.all([
	createEngine(), fetched('schema.json', 'json'), fetched('layout.json', 'json'),
	fetched('demo/rom.json', 'json'), fetched('demo/performance.json', 'text'), fetched('demo/performances.json', 'json')]);
mark('loaded');
if (!engine._ed_init(48000, TGs, 16, 0)) throw new Error('the engine did not start');
const schema = completeSchema(rawSchema, engine);
// the synths (core/core.js): the DX7, and those described in cores/. One whose description does not come, or is not
// this engine's, is not offered; a TG that plays it is kept as it is
const descriptions = await Promise.all((rawSchema.cores ?? []).map(name => fetched(`cores/${name}.json`, 'json')
	.then(async d => ({ ...d, module: d.code && await import(`../cores/${name}.js`) }))
	.catch(e => { console.warn(`the synth ${name}: ${e.message}`); return null; })));
const cores = createCores(schema, engine, descriptions.filter(Boolean)), DX7 = cores.first;
for (const { name, why } of cores.refused) console.warn(`the synth ${name} is not offered: ${why}`);
const Pi = piProtocol(rawSchema.sysex);	// the Pi's upload protocol (upload.lua)

// the editor's files (perffile.js): read as the Pi reads them
const files = perfFiles(schema, cores, { tgs: TGs });
const saved = checked(keeping.read(), TGs, { readTG: files.older,
	voice: (v, tg) => {			// (a synth that is not here: any; kept by a page that did not have it: in core)
		const core = tg ? cores.of(tg) : DX7;
		return core?.valid(v) || (core !== DX7 && typeof v?.name === 'string' && (!core || !!tg.core?.[core.Name]));
	} });
if (saved.damaged) {
	keeping.aside();
	alert(`Part of what the browser kept of the last visit is damaged, and is left out${saved.edit ? '' : ': the edit is the demo\'s'}. All of it is put aside in the browser's local storage, as ${Store}-damaged, until Reset.`);
}
const demo = files.read(demoText, 'performance').value;
// the kept voices, and the performances to pick from
// the banks to pick voices from: the ROM, and those loaded
const banks = createBanks([rom], saved.banks);
const kept = createList(saved.kept, { names: () => banks.voices().map(v => v.name.trimEnd()) });
// (each synth has its own: a voice of one is none of another's. banks and kept: the DX7's)
const lists = new Map(cores.list.map(c => {
	if (c === DX7) return [c, { banks, kept }];
	const own = createBanks(c.banks);
	return [c, { banks: own, kept: createList(saved.synths[c.Name], { names: () => own.voices().map(v => v.name.trimEnd()) }) }];
}));
const making = createBank(saved.making, DX7);	// (a DX7 bank being made)
const perfs = createList(saved.perfs ?? [{ label: demo.name, value: demo }]);
const state = createState(saved.edit ?? structuredClone(demo));

// kept, a moment after each change, and as the page goes (a run of steps ended, and a library looked through
// left as by its Back)
for (const what of [perfs, ...[...lists.values()].flatMap(l => [l.banks, l.kept])]) what.watch(keeping.later);
state.watch('*', keeping.later);
making.state.watch('*', keeping.later);
addEventListener('storage', e => { if (e.key === Store || e.key === null) keeping.taken(); });
addEventListener('pagehide', () => { endRun(); library.leave(); keeping.flush(); });
document.addEventListener('visibilitychange', () => { if (document.hidden) { endRun(); keeping.flush(); } });

// ---- the sound: the engine follows the edit (a change at a time, or many
// at once: one sync for them all)

mark('ready');
const audio = startAudio({ tgs: TGs });
mark('audio');
// (one quiet line, over the page: nothing moves for it)
audio.onLate(late => { document.getElementById('late').hidden = !late; });
const preparing = createState({}, { flat: true, limit: 0 });	// (what a TG's voice waits for: prepare.js)
audio.onPrepared((t, now) => preparing.put(`${t}`, now));
const sound = createSound({ schema, cores, engine, call: audio.call, tgs: TGs });
// What plays: the edit, but for a TG compared with its voice as it was (compare, below)
const compared = new Map();		// TG -> { voice_data, volume }
const playing = () => (compared.size ? { ...state.root, tg: state.root.tg.map((tg, t) => ({ ...tg, ...compared.get(t) })) } : state.root);
const heard = t => playing().tg[t];
// An export has what is heard: said, where that is not the edit
function exported(tgs, saved) {
	const as = tgs.filter(t => compared.has(t)).map(t => t + 1);
	if (saved && as.length) say(`Exported as you hear it: TG ${as.join(', ')} with the voice as it was. Press Compare again for the edited one`);
}
sound.sync(state.root);
{
	state.watch('*', coalesce(() => sound.sync(playing()), queueMicrotask));
	const button = document.getElementById('sound');
	let failed = false;		// (no sound at all: the button says why, and stays so)
	const shown = () => {
		if (failed) return;
		const on = audio.on;
		button.textContent = on ? 'Sound on' : 'Sound off';
		button.classList.toggle('on', on);
	};
	audio.onChange(shown);
	button.addEventListener('click', () => audio.setOn(!audio.on));
	// asleep (audio.js: suspended while silent), a key or click wakes the
	// sound before what it plays arrives
	for (const g of ['pointerdown', 'keydown']) document.addEventListener(g, () => audio.wake(), true);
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

const { fromJSON, saveFile, saveDX7 } = fileIO(files, DX7.voices);

// the voice of TG t for a DX7 file (files.js)
const dx7Voice = (t, what = '', tg = state.get(`tg.${t}`)) => {
	return { voice: tg.voice_data, what, also: DX7.tgLost(tg, t, state.root.mod) };
};

// ---- the performance: pick one, name it, import, export

// The card's own (its showcase and its start-up performance), to try: each read when it is first picked
const cardPerfs = showcase.map(p => ({ label: p.name, body: p, value: null }));
function cardPerf(i) {
	const c = cardPerfs[i];
	return (c.value ??= files.read(files.text('performance', c.body), 'performance').value);
}
function pickPerf(value, label) {
	perfs.keep(plain(state.root), state.root.name, cardPerfs.flatMap(c => (c.value ? [c.value] : [])));
	state.begin(`performance: ${label}`);
	setTree(state, '', structuredClone(value));
	state.end();
}
function importPerf(picked) {
	const edit = fromJSON(picked, 'performance');
	if (!edit) return;
	const e = perfs.add(edit, edit.name);
	pickPerf(e.value, e.label);
}
{
	const select = document.getElementById('perf');
	const name = document.getElementById('perfname');
	name.maxLength = Pi.MaxName;
	const forget = document.getElementById('perfforget');
	const current = new Option('', 'current');
	const card = Object.assign(document.createElement('optgroup'), { label: 'On the release\'s card' });
	card.append(...cardPerfs.map((c, i) => new Option(c.label, `card${i}`)));
	const fill = () => select.replaceChildren(current, ...perfs.entries.map((e, i) => new Option(e.label, i)), card);
	const sync = () => {
		const i = perfs.find(state.root), own = i < 0 ? cardPerfs.findIndex(c => c.value && equal(c.value, plain(state.root))) : -1;
		current.hidden = i >= 0 || own >= 0;
		current.textContent = perfs.label(state.root, state.root.name);
		select.value = i >= 0 ? i : own >= 0 ? `card${own}` : 'current';
		forget.disabled = i < 0;
		forget.title = i < 0 ? 'Forgets a kept performance, once picked' : `Forget the kept performance ${perfs.entries[i].label}`;
		if (document.activeElement !== name) name.value = state.root.name ?? '';
	};
	select.addEventListener('change', () => {
		if (select.value === 'current') return;
		if (select.value.startsWith('card')) {
			const i = +select.value.slice(4);
			return pickPerf(cardPerf(i), cardPerfs[i].label);
		}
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
		if (picked) importPerf(picked);
	});
	document.getElementById('perfexport').addEventListener('click', () =>
		exported([...compared.keys()], saveFile('performance', playing(), state.root.name)));

	state.watch('*', coalesce(sync, requestAnimationFrame));
	perfs.watch(() => { fill(); sync(); });
	fill();
	sync();
}

// ---- a TG: import, export (on its tab)

const coreOf = t => cores.of(state.get(`tg.${t}`));		// (null: the Pi's alone)
// the synth that TG t plays, if it is not here, so that there is no voice of it to edit
const foreign = t => cores.foreign(state.get(`tg.${t}`));
// the voice of TG t, kept before another takes its place
const keepVoice = t => {
	const l = lists.get(coreOf(t));
	l?.kept.keep(state.get(`tg.${t}.voice_data`), state.get(`tg.${t}.voice_data.name`), l.banks.voices());
};

// tg, to take the place of TG t, with the voices that t had on other synths, and the one it plays: choosing that synth again
// has them back (library.js's changeSynth)
function withSounds(t, tg) {
	const { [cores.of(tg)?.Name]: _, ...sounds } = { ...plain(state.get(`tg.${t}.sounds`)) };
	const was = coreOf(t), voice = state.get(`tg.${t}.voice_data`);
	if (was && was !== cores.of(tg) && voice) sounds[was.Name] = plain(voice);
	return Object.keys(sounds).length ? { ...tg, sounds } : tg;
}

async function importTG(t, picked) {
	picked ??= await pickFile('.json,.syx,.zip,application/json');
	if (!picked) return;
	const other = coreOf(t) !== DX7;
	const notHere = () => alert(`${picked.name}: TG ${t + 1} plays the synth ${state.get(`tg.${t}.synth`)}, which has no DX7 voices. Choose DX7 as its synth first, or import a whole TG (JSON) here.`);
	if (/\.zip$/i.test(picked.name)) return other ? notHere() : library.add([picked], t);	// (its voices: into the library)
	const root = `tg.${t}`;
	if (!isJSON(picked.bytes)) {
		let got;
		try { got = DX7.voices.read(picked.bytes); } catch (e) { return alert(`${picked.name}: ${e.message}.`); }
		if (other) return notHere();
		if (got.voice) return pickVoice(banks, kept, state, `${root}.voice_data`, got.voice, `import: ${got.voice.name}`);
		// a bank: listed, and shown in this TG's selector to pick from
		const b = banks.add(bankName(picked.name), got.bank);
		tabs.get(`tg${t}`).element?.querySelector('.patch')?.dispatchEvent(new CustomEvent('bank', { detail: b }));
		return;
	}
	const tg = fromJSON(picked, 'tg');
	if (!tg) return;
	const voice = `${root}.voice_data`;
	if (tg.voice_data) keepVoice(t);	// (replaced: kept)
	else tg.voice_data = other ? DX7.initVoice() : structuredClone(state.get(voice));	// (none: this TG's kept)
	state.begin(`import: TG ${t + 1}, ${tg.voice_data?.name ?? ''}`);
	setTree(state, root, withSounds(t, tg));
	state.end();
}
// the library of voices (ui/librarydialog.js)
const library = libraryDialog({ state, sound, voices: DX7.voices,
	keep: voice => kept.keep(voice, voice?.name, banks.voices()) });

// ---- files dropped on the page (drop.js): for the TG under them, or the one shown last

// (which synths do)
const takers = name => {
	const who = cores.list.filter(c => c.takes?.(name)).map(c => c.Label);
	return who.length ? ` (${who.join(', ')}: yes)` : '';
};
async function importDropped(files, t) {
	const kinds = files.map(kindOf), all = k => files.filter((f, i) => kinds[i] === k);
	const voices = [...all('dx7'), ...all('zip')], wrong = [];
	for (const f of all('performance')) importPerf(f);
	const [one, ...more] = all('tg');
	if (one) await importTG(t, one);
	if (more.length) wrong.push(`one TG at a time: ${one.name} is there, not ${more.map(f => f.name).join(', ')}`);
	if (voices.length === 1) await importTG(t, voices[0]);
	else if (voices.length) {			// (many: into the library, for a TG that plays the DX7)
		const to = [t, ...state.root.tg.keys()].find(k => coreOf(k) === DX7);
		if (to === undefined) wrong.push('DX7 voices need a TG that plays the DX7');
		else await library.add(voices, to);
	}
	for (const f of all('sound')) {
		const c = coreOf(t), got = c?.takes?.(f.name);
		if (!got) { wrong.push(`${f.name}: TG ${t + 1} plays ${c?.Label ?? 'a synth that is not here'}, which does not take it${takers(f.name)}`); continue; }
		keepVoice(t);
		state.begin(`file: TG ${t + 1}, ${f.name}`);
		state.set(`tg.${t}.voice_data.${got.path}`, got.value);
		state.end();
		say(`TG ${t + 1} names ${f.name}. Copy the file to the Pi's card, as ${got.to}: it is heard there, not here`);
	}
	for (const f of all('lua')) wrong.push(`${f.name}: a Lua file goes to the Pi itself: a script by Pi over MIDI…, a performance onto its card`);
	for (const f of [...all('json'), ...all('other')]) wrong.push(`${f.name}: not a file that the editor knows`);
	if (wrong.length) alert(wrong.join('\n\n'));
}
dropZone({ take: importDropped, where(target) {
	const on = [...tabs].find(([id, tab]) => id.startsWith('tg') && tab.label.contains(target));
	return on ? +on[0].slice(2) : played;
} });

// a DX7 bank put together (ui/bankdialog.js)
bankDialog({ bank: making, voices: DX7.voices, library, save: () => saveDX7(making.entries(), making.state.root.name),
	sources: () => [
		{ id: 'tgs', label: 'The TGs\' voices', voices: state.root.tg.flatMap((tg, t) => (cores.of(tg) === DX7
			? [{ name: tg.voice_data.name, where: `TG ${t + 1}`, place: () => dx7Voice(t) }] : [])) },
		{ id: 'kept', label: 'Kept voices', voices: kept.entries.map(e => ({ name: e.label, place: () => ({ voice: e.value }) })) },
		...banks.list.map((b, i) => ({ id: `bank${i}`, label: b.name, voices: b.voices.map((v, k) => ({ name: v.name, where: `${k + 1}`, place: () => ({ voice: v }) })) })),
	] });

// ---- how loud: the TGs' volumes matched, a voice compared with what it was

let meter = null;			// (loudness.js's: an engine of its own, started when it is first wanted)
const measured = () => (meter ??= createMeter({ createEngine, schema, cores, engine }).catch(e => { meter = null; throw e; }));

// The volumes that make the TGs that play alike, set as one step
async function matchLevels(button) {
	const sounding = state.root.tg.map((tg, t) => t).filter(t => state.get(`tg.${t}.channel`) !== 'off');
	const on = sounding.filter(t => !foreign(t)), left = sounding.filter(foreign);
	const without = left.length ? ` (left out, as only the Pi plays ${left.length > 1 ? 'them' : 'it'}: TG ${left.map(t => t + 1).join(', ')})` : '';
	if (on.length < 2) return say(`Match levels: two TGs that play, at least${without}`);
	button.disabled = true;
	const before = on.map(t => plain(state.get(`tg.${t}`)));
	try {
		const m = await measured();
		const got = await m.match(before, (done, of) => say(`Measuring… ${Math.round(100 * done / of)}%`));
		const moved = on.flatMap((t, i) => (got[i] && got[i].volume !== got[i].was ? [[t, got[i]]] : []));
		if (!on.every((t, i) => equal(plain(state.get(`tg.${t}`)), before[i]))) return say('Not matched: the TGs were changed meanwhile');
		state.begin('match levels');
		for (const [t, { volume }] of moved) state.set(`tg.${t}.volume`, volume);
		state.end();
		say((moved.length ? `Volumes: ${moved.map(([t, g]) => `TG ${t + 1} ${g.was} → ${g.volume}`).join(', ')}` : 'The TGs are as loud as each other') + without);
	} catch (e) { say(`Not measured: ${e.message}`); } finally { button.disabled = false; }
}

// A TG's voice as it was when it came (picked, imported, pasted, with a performance), or was marked
const asItWas = state.root.tg.map(({ synth, voice_data }) => plain({ synth, voice_data }));
let lastStep = state.history().at(-1);
const before = new WeakMap();		// a step that brought voices -> what was as it was before it, for its undo
state.watch('#history', () => {
	const step = state.history().at(-1);
	if (step === lastStep) return;
	const undone = lastStep && state.future().at(-1) === lastStep ? lastStep : null;
	lastStep = step;
	if (undone) {
		for (const [t, was] of before.get(undone) ?? []) asItWas[t] = was;
		return;
	}
	if (!/^(voice|synth|import|paste|performance|unison): /.test(step?.label ?? '')) return;
	const came = new Set(step.changes.flatMap(c => /^tg\.(\d+)\.voice_data(\.|$)/.exec(c.path)?.[1] ?? []));
	before.set(step, [...came].map(t => [t, asItWas[t]]));
	for (const t of came) markVoice(t);
});
function markVoice(t) { asItWas[t] = plain({ synth: state.get(`tg.${t}.synth`), voice_data: state.get(`tg.${t}.voice_data`) }); }
const compareButtons = new Map();
function stopComparing(t) {
	if (!compared.delete(t)) return;
	compareButtons.get(t)?.classList.remove('lit');
	sound.sync(playing());
}
// The TG plays its voice as it was, at a volume that makes it as loud as it is now; and back
async function compare(t) {
	if (compared.has(t)) { stopComparing(t); return say(`TG ${t + 1}: its voice as it is now`); }
	const tg = plain(state.get(`tg.${t}`)), { synth, voice_data: voice } = asItWas[t];
	if (!voice || synth !== tg.synth || equal(voice, tg.voice_data)) return say(`TG ${t + 1}: its voice is as it was`);
	say('Measuring…');
	let m, lufs;
	try {
		m = await measured();
		await m.ready([tg, { ...tg, voice_data: voice }]);
		lufs = m.tg(tg);
	} catch (e) { return say(`Not compared: ${e.message}`); }
	if (!equal(plain(state.get(`tg.${t}`)), tg)) return say('Not compared: the voice was changed meanwhile');
	const volume = Number.isFinite(lufs) ? m.volume({ ...tg, voice_data: voice }, lufs).volume : tg.volume;
	compared.set(t, { voice_data: voice, volume });
	compareButtons.get(t)?.classList.add('lit');
	sound.sync(playing());
	say(`TG ${t + 1}: its voice as it was, as loud as it is now. Press Compare again, or change it, to go back`);
}
state.watch('*', (v, path) => {
	const t = /^tg\.(\d+)\./.exec(path)?.[1];
	if (path === '' || path === 'tg') for (const k of [...compared.keys()]) stopComparing(k);
	else if (t !== undefined) stopComparing(+t);
});

// unison: every TG a copy of this one, detuned evenly across the range in
// a random order (the performance before is kept, and it is one undo step:
// nothing is lost, so it does not ask)
const UnisonCents = 7;
function unisonFrom(t) {
	const name = state.get(`tg.${t}.voice_data.name`) ?? 'its voice';
	perfs.keep(plain(state.root), state.root.name);
	const copies = unison(alone(t), TGs, UnisonCents);
	state.begin(`unison: TG ${t + 1}, ${name}`);
	copies.forEach((tg, u) => setTree(state, `tg.${u}`, tg));
	state.end();
	say(`Unison of TG ${t + 1} (Undo reverses it)`);
}
// copy and paste: a TG, settings and voice, kept here and put on the
// clipboard as a TG file's JSON (so it pastes into another tab, or as
// text); a paste replaces a TG with it, keeping that TG's MIDI channel,
// as one undo step (the voice it replaces is kept, as an import's)
let copied = null;
// (without the voices it had on other synths)
const alone = t => plain({ ...state.get(`tg.${t}`), sounds: undefined });
const status = document.getElementById('status');	// (the last change, or what was just done)
const say = (text, step = false) => {		// step: the last one's name, cut short if there is no room
	status.textContent = status.title = text;
	status.classList.toggle('step', step);
};
function copyTG(t) {
	copied = alone(t);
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
	const now = withSounds(t, pasteInto(from.tg, plain(state.get(root))));
	now.voice_data ??= DX7.initVoice();
	if (from.tg.voice_data) keepVoice(t);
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
	const button = (text, hint, fn, className = '') => {
		const b = Object.assign(document.createElement('button'), { textContent: text, title: hint, className });
		b.addEventListener('click', fn);
		return b;
	};
	const comparing = button('Compare', 'Hear the voice as it was when it came to this TG (or was marked), as loud as it is now, and back', () => compare(t), 'ofvoice');
	compareButtons.set(t, comparing);
	bar.append(
		button('Library…', 'Find a voice by name among your DX7 files and zips of them, and hear each as you come to it', () => library.open(t), 'ofvoice ofdx7'),
		comparing,
		button('Mark', 'Compare with the voice as it is now, from here on', () => {
			stopComparing(t);
			markVoice(t);
			say(`TG ${t + 1}: Compare has the voice as it is now`);
		}, 'ofvoice'),
		button('Import…', 'A TG file (JSON): its settings and voice, in place of this TG\'s; or a DX7 file (.syx): a voice, into this TG, or a bank, into the bank list', () => importTG(t)),
		button('Export TG…', 'This TG\'s settings and voice, as a TG file (JSON)', () =>
			exported([t], saveFile('tg', heard(t), `${heard(t).voice_data?.name ?? 'voice'} (TG ${t + 1})`))),
		button('Export voice…', 'This TG\'s voice, as a DX7 single voice dump (.syx)', () =>
			exported([t], saveDX7([dx7Voice(t, '', heard(t))], heard(t).voice_data?.name ?? 'voice')), 'ofvoice ofdx7'),
		button('Unison', `Every TG a copy of this one, detuned evenly across -${UnisonCents} to +${UnisonCents} cents, in a random order (Undo puts them back)`, () => unisonFrom(t)),
		button('Copy', 'This TG, its settings and voice, to paste into another (Ctrl+C)', () => {
			const text = copyTG(t);
			navigator.clipboard?.writeText(text).catch(() => {});
		}),
		button('Paste', 'The TG copied, in place of this one\'s settings and voice; this TG keeps its MIDI channel (Ctrl+V; Undo puts it back)', () => pasteButton(t)));
	return bar;
}

// ---- the tabs

// What a TG's tab has under its buttons: the panel of the synth that it plays, on a scope of the state (state.js), so
// that it can be taken away for another's
function panelOf(t, on) {
	const core = coreOf(t) ?? DX7, { tab, schema: fields } = core.panel(layout.tg);	// (not here: the DX7's, pale)
	const own = lists.get(core);
	return renderTab(tab, fields, on, { tg: t, tgn: t + 1 }, {
		patch: (item, root) => patchSelector(own.banks, own.kept, on, root),
		...core.widgets(on, { preparing, t }),
	});
}

// ---- the synth of a TG (its dropdown). On one that it has not played: the first factory voice

function playSynth(t, core) {
	const was = coreOf(t);
	if (core !== was) changeSynth(state, t, was, core, lists.get(core).banks.list[0].voices[0]);
}
// (what people read, and the name that files and the Pi have, if that is another)
const synthLabel = ({ Name, Label }, i) => (i === 0 || Label.toLowerCase().includes(Name) ? Label : `${Label} (${Name})`);
function synthPick(t) {
	const pick = document.createElement('select'), label = document.createElement('label'), note = document.createElement('span');
	pick.className = 'pick';
	pick.setAttribute('aria-label', 'Synth');
	pick.title = 'The synth that this TG plays. Its voice on the one before is kept, and is back with it';
	pick.append(...cores.list.map((c, i) => new Option(synthLabel(c, i), c.Name)));
	const other = new Option('', '-');	// (one that is not here)
	label.dataset.path = `tg.${t}.synth`;
	label.className = 'synthpick';
	note.className = 'synthnote';
	const show = () => {
		const s = foreign(t), core = coreOf(t);
		other.textContent = `${s} (on the Pi alone)`;
		if (s) pick.append(other); else other.remove();
		pick.value = s ? '-' : core.Name;
		note.textContent = core && core !== DX7 ? 'On a Pi, it needs lua-1.8 or later, and not its kernel with the DX7 alone.' : '';
	};
	pick.addEventListener('change', () => {
		const core = cores.list.find(c => c.Name === pick.value);
		if (core) playSynth(t, core);
	});
	state.watch(`tg.${t}.synth`, show);
	show();
	label.append('Synth', pick);
	return [label, note];
}

const page = document.getElementById('page');
const parts = document.getElementById('parts');
const phone = Object.fromEntries(['undo', 'redo', 'title', 'menu'].map(k => [k, document.getElementById(`phone${k}`)]));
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
const play = createState({ volume: Number.isFinite(pagePrefs.volume) ? clamp(pagePrefs.volume, 0, 127) : 127, mod_wheel: 0, bend: 0 }, { limit: 0 });
const Bend = 8192;			// (a bend of 100%: midi.lua's 14 bits less 0x2000)
const toBend = v => Math.round(v < 0 ? v * Bend / 100 : v * (Bend - 1) / 100);
play.watch('volume', v => { sound.volume(v); pagePrefs.volume = v; pagePrefs.save(); });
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

// ---- MIDI in and the MIDI file (ui/midiheader.js)

const { player, midiIn } = midiHeader({ sound, audio, target });

// ---- The Pi over MIDI (ui/topidialog.js)

piDialog({ Pi, files, state, cores, perfs, pickPerf });

// a tab: its label in the bar (className more of its classes, content
// what it shows), its element made by make() when first shown
function addTab(id, make, className, ...content) {
	const label = document.createElement('div');
	label.className = `tablabel ${className}`.trim();
	label.dataset.short = id.startsWith('tg') ? +id.slice(2) + 1 : id === 'perf' ? 'FX' : '?';	// (the Phone layout's)
	label.setAttribute('role', 'tab');
	label.tabIndex = 0;
	label.append(...content);
	label.addEventListener('click', e => { if (!e.target.closest('.ms')) show(id); });
	label.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); show(id); } });
	tabs.set(id, { label, element: null, make });
	nav.append(label);
}
// (the parts are those of the TG's synth)
let fitted = null;
function fitParts() {
	const there = (coreOf(played) ?? DX7).Parts;
	if (there !== fitted) {
		fitted = there;
		parts.replaceChildren(...there.map(([id, text]) => {
			const b = Object.assign(document.createElement('button'), { textContent: text });
			b.dataset.part = id;
			return b;
		}));
	}
	const now = document.documentElement.dataset.part;
	showPart(there.some(([id]) => id === now) ? now : there[0][0]);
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
	parts.hidden = !id.startsWith('tg');
	fitParts();
	phoneTitle();
	showKeys();
}
// the Phone layout's bar: what is shown, undo and redo, and the menu
const phoneTitle = () => {
	phone.title.textContent = !shown?.startsWith('tg') ? layout.performance.title
		: `TG ${played + 1}  ${tabs.get(`tg${played}`).label.querySelector('.voice').textContent}`;
};
function phoneMenu(open) {
	document.documentElement.toggleAttribute('data-menu', open);
	phone.menu.setAttribute('aria-expanded', open);
	phone.menu.textContent = open ? 'Done' : 'Menu';
	scrollTo(0, 0);
}
// the Phone layout shows a part of a TG's tab at a time: 'voice', 'op1' to
// 'op6' or 'tg' (css/phone.css; the other layouts show all of it)
function showPart(part) {
	document.documentElement.dataset.part = part;
	for (const b of parts.children) b.setAttribute('aria-pressed', b.dataset.part === part);
	// (a synth whose panel is made for it: by its groups' parts, css/phone.css)
	for (const tab of page.querySelectorAll('.tab-tg.fitted')) {
		for (const el of tab.querySelectorAll('[data-part]')) el.classList.toggle('away', el.dataset.part !== part);
		for (const area of tab.querySelectorAll('.area')) area.classList.toggle('away', [...area.children].every(el => el.dataset.part && el.classList.contains('away')));
	}
}
// the part a control of the tab is in
function partOf(el) {
	const area = el.closest('.area');
	if (!area) return document.documentElement.dataset.part;	// (the synth's dropdown: always in sight)
	const made = el.closest('.group[data-part]');
	if (made) return made.dataset.part;
	if (area.classList.contains('area-voice')) return 'voice';
	if (!area.classList.contains('area-ops')) return 'tg';
	return `op${[...area.children].indexOf(el.closest('.group')) + 1}`;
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
	// (a TG that plays another synth: the Pi's alone; its own settings can be changed here, no voice)
	const showName = () => {
		const s = foreign(t), label = tabs.get(`tg${t}`)?.label;
		name.textContent = s ? `synth ${s}` : state.get(`tg.${t}.voice_data.name`) ?? '';
		label?.classList.toggle('foreign', !!s);
		if (label) label.title = s ? `This TG plays the synth ${s}, which only the Pi plays: it is kept as it is` : coreOf(t).Label;
		phoneTitle();
	};
	for (const path of ['voice_data.name', 'synth']) state.watch(`tg.${t}.${path}`, showName);
	addTab(`tg${t}`, () => {
		const wrap = document.createElement('section'), note = document.createElement('p');
		wrap.className = 'tabwrap';
		note.className = 'foreignnote';
		let on = null, panel = null, of;
		const make = () => {
			const core = coreOf(t), s = foreign(t);
			if (core === of && !s) return;
			of = core;
			on?.stop();
			on = scope(state);
			const now = panelOf(t, on);
			if (panel) panel.replaceWith(now); else wrap.append(now);
			panel = now;
			note.hidden = !s;
			wrap.classList.toggle('foreign', !!s);
			for (const el of wrap.querySelectorAll('.area-voice, .area-ops')) el.inert = !!s;
			for (const b of wrap.querySelectorAll('.tgbar .ofvoice')) b.disabled = !!s;
			for (const b of wrap.querySelectorAll('.tgbar .ofdx7')) b.hidden = !s && core !== DX7;
			note.textContent = `This TG plays the synth ${s}, which only the Pi plays. Its volume, channel, sends and the other settings of a TG can be changed here. Its voice stays as it is: the live page has it.`;
			if (t === played) fitParts();
		};
		const head = document.createElement('div');
		head.className = 'tghead';
		const [pick, needs] = synthPick(t);
		head.append(Object.assign(document.createElement('span'), { className: 'title', textContent: layout.tg.title.replace('{tgn}', t + 1) }),
			pick, tgBar(t), needs);
		wrap.append(head, note);
		make();
		state.watch(`tg.${t}.synth`, coalesce(make, queueMicrotask));	// (once the voice is there too)
		return wrap;
	}, '', top, name);
	showName();
}
addTab('perf', () => {
	const wrap = document.createElement('section'), bar = document.createElement('div');
	wrap.className = 'tabwrap';
	bar.className = 'tgbar';
	const match = Object.assign(document.createElement('button'), { textContent: 'Match levels',
		title: 'The TGs\' volumes set so that each is as loud as the others: each is measured, playing a few notes in its range (Undo puts them back)' });
	match.addEventListener('click', () => matchLevels(match));
	bar.append(match);
	wrap.append(bar, renderTab(layout.performance, schema, state, {}));
	return wrap;
}, 'perf', layout.performance.title);
// Help: help.html, made from docs/patch_editor.md (tools/md2html.py)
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
}, 'perf help', 'Help');
mutesolo();
phone.undo.addEventListener('click', () => undo.click());
phone.redo.addEventListener('click', () => redo.click());
phone.menu.addEventListener('click', () => phoneMenu(!document.documentElement.hasAttribute('data-menu')));
parts.addEventListener('click', e => {
	const b = e.target.closest('button');
	if (b) showPart(b.dataset.part);
});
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
			if (!first) {
				first = el;
				if (el.closest('.tab-tg')) showPart(partOf(el));
			}
			el.classList.remove('flash');
			void el.offsetWidth;		// (to start the animation again)
			el.classList.add('flash');
		}
		const box = first?.getBoundingClientRect();
		if (box && (box.top < 0 || box.bottom > innerHeight)) first.scrollIntoView({ block: 'center' });
	});
}

const undo = document.getElementById('undo'), redo = document.getElementById('redo');
const refresh = () => {
	phone.undo.disabled = undo.disabled = !state.canUndo();
	phone.redo.disabled = redo.disabled = !state.canRedo();
	const last = state.history().at(-1);
	// (a step of one value: which, by the name that its tooltip has. The path counts TGs and operators from 0)
	const path = last?.changes.length === 1 ? last.changes[0].path : null;
	say(path ? luaName(path) ?? path.split('.').at(-1) : last?.label ?? '', true);
};
state.watch('#history', refresh);
// (a run of steps still open, ended first: it is what undo takes back)
const go = back => { endRun(); reveal(back ? state.undo() : state.redo()); };
undo.addEventListener('click', () => go(true));
redo.addEventListener('click', () => go(false));
document.addEventListener('keydown', e => {
	if (e.target.tagName === 'INPUT') return;
	const k = e.key.toLowerCase();
	if ((e.ctrlKey || e.metaKey) && k === 'z') { e.preventDefault(); go(!e.shiftKey); }
	else if ((e.ctrlKey || e.metaKey) && k === 'y') { e.preventDefault(); go(false); }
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

// the look: Plain (theme.css, ''), or a theme in css/themes.css; the
// layout of a TG's tab: Standard (''), Wide (css/layout.css) or Phone
// (css/phone.css). One picked is kept; one not offered is the first offered.
for (const [key, first] of [['theme', pagePrefs.theme], ['layout', pagePrefs.layout ?? windowLayout()]]) {
	const pick = document.getElementById(key);
	const set = name => {
		if (![...pick.options].some(o => o.value === name)) name = pick.options[0].value;
		pick.value = name;
		if (name || key === 'theme') document.documentElement.dataset[key] = name;
		else delete document.documentElement.dataset[key];
	};
	set(first);
	pick.addEventListener('change', () => {
		set(pick.value);
		pagePrefs[key] = pick.value;
		pagePrefs.save();
	});
}
refresh();
window.editor = { state, schema, cores, lists, preparing, playSynth, show, session, kept, perfs, banks, sound, audio, keys, play, player, midiIn, library, compared, measured, making };
