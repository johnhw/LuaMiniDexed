// librarydialog.js: the library of voices (js/voicelibrary.js) looked through, in a dialog: type part of a name,
// and step through what is found: each voice is in the TG, and heard, as it is come to.
// "Use it" (Enter) keeps the one shown, "Back" (Esc) puts the TG's own voice back: one step to undo, or none.
//
//   const d = libraryDialog({ state, sound, voices, keep })
//     state, sound   the edit's; voices: core.voices (dx7.js)
//     keep(voice)    keeps the voice another took the place of (editor.js)
//   d.open(t)              for TG t
//   d.leave()              closes it as Back does, if it is open
//   d.library, d.ready()   what is looked through (voicelibrary.js's), and a promise: what the browser kept is in it
//   d.add(files, t)        files [{ name, bytes }] into the library, then as open

import { readFiles } from '../drop.js';
import { setTree } from '../library.js';
import { createStore, createVoiceLibrary } from '../voicelibrary.js';
import { coalesce, plain, prefs } from '../util.js';

const Note = 60, Velocity = 100, Held = 700;		// (what is heard of each: ms)

export function libraryDialog({ state, sound, voices, keep }) {
	const by = id => document.getElementById(id);
	const dialog = by('librarydialog'), find = by('libraryfind'), list = by('librarylist'), found = by('libraryfound');
	const files = by('libraryfiles'), forget = by('libraryforget'), status = by('librarystatus'), hear = by('libraryhear');
	const L = createVoiceLibrary({ unpack: voices.unpacked });
	const store = createStore();
	const kept = prefs('minidexed-editor-library', { hear: true });
	let ready = null;		// (what the browser kept, read once: a promise)
	let tg = null, was = null, at = -1, ids = [], stepping = false, off = null;
	const root = () => `tg.${tg}.voice_data`;
	const say = (text, bad = false) => { status.textContent = text; status.classList.toggle('bad', bad); };

	const read = () => (ready ??= store.all().then(async all => {
		for (const { name, bytes } of all) {
			say(`Reading ${name}…`);
			await L.add(name, bytes).catch(() => 0);
		}
		say('');
	}).catch(e => say(`What was kept of it could not be read (${e.message}).`, true)));

	function fill() {
		const { found: some, total } = L.find(find.value);
		ids = some;
		at = -1;
		list.replaceChildren(...ids.map((id, i) => {
			const li = document.createElement('li');
			const name = document.createElement('b'), where = document.createElement('span');
			name.textContent = L.name(id);
			where.textContent = L.where(id);
			li.append(name, where);
			li.setAttribute('role', 'option');
			li.dataset.i = i;
			return li;
		}));
		list.scrollTop = 0;
		found.textContent = !L.count ? 'Nothing in it yet: add .syx files, or zips of them.'
			: total > ids.length ? `${ids.length} of ${total}: type more to narrow it` : `${total} ${total === 1 ? 'voice' : 'voices'}`;
		files.replaceChildren(...L.files.map(f => new Option(`${f.name} (${f.voices})`, f.name)));
		files.hidden = forget.hidden = !L.files.length;
	}
	const later = coalesce(fill, fn => setTimeout(fn, 80));

	function show(i) {
		if (!ids.length) return;
		i = Math.max(0, Math.min(ids.length - 1, i));
		if (i === at) return;
		list.children[at]?.removeAttribute('aria-selected');
		at = i;
		const li = list.children[i];
		li.setAttribute('aria-selected', 'true');
		li.scrollIntoView({ block: 'nearest' });
		if (!stepping) { state.begin('voice: from the library'); stepping = true; }
		setTree(state, root(), voices.toTable(L.bytes(ids[i])));
		quiet();
		if (!hear.checked) return;
		const to = { tg, source: 'library' };
		setTimeout(() => { if (at === i && dialog.open) sound.noteOn(to, Note, Velocity); });	// (once the voice is there)
		off = setTimeout(() => { off = null; sound.noteOff(to, Note); }, Held);
	}
	function quiet() {
		if (off === null) return;
		clearTimeout(off);
		off = null;
		sound.noteOff({ tg, source: 'library' }, Note);
	}
	function close(use) {
		quiet();
		if (stepping) {
			if (use) keep(was);
			else setTree(state, root(), was);
			state.end();
			stepping = false;
		}
		dialog.close();
	}

	async function add(some) {
		await read();
		let came = 0;
		const wrong = [];
		for (const { name: own, bytes } of some) {
			const name = L.nameFor(own, bytes), damaged = [];
			say(`Reading ${name}…`);
			await new Promise(r => setTimeout(r));
			try {
				const n = await L.add(name, bytes, damaged);
				if (damaged.length) wrong.push(`${name}: ${damaged.length} damaged, left out: ${damaged.slice(0, 3).join(', ')}${damaged.length > 3 ? '…' : ''}`);
				if (!n) { if (!damaged.length) wrong.push(`${name}: no DX7 voices in it`); continue; }
				came += n;
				await store.put(name, bytes).catch(e => wrong.push(`${name}: not kept by the browser (${e.message}): gone when the page is closed`));
			} catch (e) { wrong.push(`${name}: ${e.message}`); }
		}
		say([...(came || !wrong.length ? [`${came} voices added`] : []), ...wrong].join('; ') + '.', wrong.length > 0);
		fill();
	}
	async function open(t) {
		tg = t;
		was = plain(state.get(root()));
		dialog.showModal();
		by('librarytitle').textContent = `Library: a voice for TG ${t + 1}`;
		find.select();
		await read();
		fill();
	}

	hear.checked = kept.hear;
	hear.addEventListener('change', () => { kept.hear = hear.checked; kept.save(); });
	find.addEventListener('input', later);
	list.addEventListener('click', e => {
		const li = e.target.closest('li');
		if (li) { show(+li.dataset.i); list.focus(); }
	});
	list.addEventListener('dblclick', () => close(true));
	dialog.addEventListener('keydown', e => {
		const step = { ArrowDown: 1, ArrowUp: -1, PageDown: 10, PageUp: -10 }[e.key];
		if (step && e.target !== files) { e.preventDefault(); e.stopPropagation(); show(at + step); }
		else if (e.key === 'Escape') { e.preventDefault(); close(false); }	// (a search box would take it, to empty itself)
		else if (e.key === 'Enter' && (e.target === find || e.target === list)) { e.preventDefault(); if (at < 0) show(0); else close(true); }
	});
	dialog.addEventListener('cancel', e => { e.preventDefault(); close(false); });
	by('libraryuse').addEventListener('click', () => close(true));
	by('libraryback').addEventListener('click', () => close(false));
	forget.addEventListener('click', async () => {
		const name = files.value;
		L.remove(name);
		await store.remove(name).catch(() => {});
		fill();
	});
	const many = async some => {
		const { got, unread } = await readFiles(some);
		if (unread.length) alert(`${unread.join(', ')}: cannot be read (a folder? Choose the files in it)`);
		if (got.length) await add(got);
	};
	by('libraryadd').addEventListener('click', () => {
		const input = Object.assign(document.createElement('input'), { type: 'file', multiple: true, accept: '.syx,.zip' });
		input.addEventListener('change', () => many(input.files));
		input.click();
	});
	dialog.addEventListener('dragover', e => e.preventDefault());
	dialog.addEventListener('drop', e => { e.preventDefault(); many(e.dataTransfer.files); });

	return { open, leave: () => { if (dialog.open) close(false); }, add: async (some, t) => { await open(t); await add(some); }, library: L, ready: read };
}
