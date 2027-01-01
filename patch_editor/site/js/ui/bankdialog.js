// bankdialog.js: a DX7 bank put together (js/bank.js), in a dialog: its 32 places on one side, and on the other the
// voices to put in them: the TGs', the kept ones, a bank's, the library's. A voice put in goes to the place chosen, and
// the next place is chosen; a place dragged on another changes places with it, and a voice dragged on one goes there.
//
//   bankDialog({ bank, voices, sources, library, save })
//     voices         core.voices (dx7.js); bank: js/bank.js's
//     sources()      the lists to take from: [{ id, label, voices: [{ name, where, place }] }], place(): what
//                    bank.put takes
//     library        librarydialog.js's: one more of them, found by its own rules
//     save()         the bank saved as a file (files.js)

import { Places } from '../bank.js';
import { bankName, pickFile } from '../files.js';
import { el } from './el.js';
import { coalesce } from '../util.js';

// A list to choose a line of: by a click, the arrows; act(i): by a double click or Enter
function lines(ul, { chosen = () => {}, act = () => {}, drop, drag }) {
	const l = {
		at: 0,
		fill(items) {
			// (the lines there are stay: one replaced between the press and the let go of a click would lose it)
			while (ul.children.length > items.length) ul.lastChild.remove();
			items.forEach(({ number = '', name, where = '', none = false }, i) => {
				const li = ul.children[i] ?? el('li', '', el('b'), el('span'));
				li.firstChild.textContent = number + name;
				li.lastChild.textContent = where;
				li.classList.toggle('none', none);
				li.setAttribute('role', 'option');
				li.draggable = !none;
				li.dataset.i = i;
				if (!li.parentNode) ul.append(li);
			});
			l.choose(l.at, false);
		},
		choose(i, scroll = true) {
			l.at = Math.max(0, Math.min(ul.children.length - 1, i));
			for (const [k, li] of [...ul.children].entries()) li.setAttribute('aria-selected', k === l.at);
			if (scroll) ul.children[l.at]?.scrollIntoView({ block: 'nearest' });
			chosen(l.at);
		},
	};
	const of = e => { const li = e.target.closest?.('li'); return li ? +li.dataset.i : null; };
	ul.addEventListener('click', e => { if (of(e) !== null) l.choose(of(e)); });
	ul.addEventListener('dblclick', e => { if (of(e) !== null) act(of(e)); });
	ul.addEventListener('keydown', e => {
		const step = { ArrowDown: 1, ArrowUp: -1, PageDown: 10, PageUp: -10, Home: -Infinity, End: Infinity }[e.key];
		if (step) l.choose(Number.isFinite(step) ? l.at + step : step < 0 ? 0 : ul.children.length - 1);
		else if (e.key === 'Enter' && ul.children.length) act(l.at);
		else return;
		e.preventDefault();
		e.stopPropagation();		// (the arrows are the PC keyboard's octaves outside)
	});
	ul.addEventListener('dragstart', e => { if (of(e) !== null) drag(of(e)); e.dataTransfer.setData('text/plain', ''); });
	if (drop) {
		ul.addEventListener('dragover', e => { if (of(e) !== null) e.preventDefault(); });
		ul.addEventListener('drop', e => { e.preventDefault(); if (of(e) !== null) drop(of(e)); });
	}
	return l;
}

export function bankDialog({ bank, voices, sources, library, save }) {
	const by = id => document.getElementById(id);
	const dialog = by('bankdialog'), name = by('bankname'), source = by('banksource'), find = by('bankfind'), status = by('bankstatus');
	const put = by('bankput'), all = by('bankall'), up = by('bankup'), down = by('bankdown'), clear = by('bankclear'), rename = by('bankrename');
	const undo = by('bankundo'), empty = by('bankempty'), out = by('banksave');
	const say = (text = '', bad = false) => { status.textContent = text; status.classList.toggle('bad', bad); };
	let found = [], dragged = null;		// (the voices listed; what is dragged: { from: 'bank' or 'voices', i })

	const places = lines(by('bankplaces'), { chosen: showPlace, drag: i => { dragged = { from: 'bank', i }; },
		drop(i) {
			if (dragged?.from === 'voices') putIn(dragged.i, i);
			else if (dragged && dragged.i !== i) { bank.swap(dragged.i, i); places.choose(i); }
			dragged = null;
		} });
	const list = lines(by('bankvoices'), { act: i => putIn(i), drag: i => { dragged = { from: 'voices', i }; } });

	function showPlace(i) {
		const p = bank.at(i);
		put.textContent = `Put in place ${i + 1}`;
		up.disabled = i === 0;
		down.disabled = i === Places - 1;
		clear.disabled = rename.disabled = !p;
		rename.value = p?.voice.name.trimEnd() ?? '';
	}
	function show() {
		places.fill(Array.from({ length: Places }, (_, i) => {
			const p = bank.at(i);
			return { number: `${i + 1}`.padStart(2) + '  ', name: p?.voice.name || (p ? '(no name)' : 'INIT VOICE'), none: !p };
		}));
		if (document.activeElement !== name) name.value = bank.state.root.name;
		undo.disabled = !bank.state.canUndo();
		empty.disabled = out.disabled = !bank.count;
	}
	function putIn(i, to = places.at) {
		if (!found[i]) return;
		bank.put(to, found[i].place());
		say(`${found[i].name} is in place ${to + 1}`);
		places.choose(to + 1);
		list.choose(i + 1);
	}

	// the voices of the list chosen that have every word typed in their names
	function fill() {
		if (source.value === 'library') {
			const L = library.library, { found: ids, total } = L.find(find.value);
			found = ids.map(id => ({ name: L.name(id), where: L.where(id), place: () => ({ voice: voices.toTable(L.bytes(id)) }) }));
			if (!L.count) say('Nothing in the library yet: Library… on a TG\'s tab adds .syx files and zips of them.');
			else say(total > ids.length ? `${ids.length} of ${total}: type more to narrow it` : '');
		} else {
			const words = find.value.toLowerCase().split(/\s+/).filter(Boolean);
			found = (sources().find(s => s.id === source.value)?.voices ?? []).filter(v => words.every(w => v.name.toLowerCase().includes(w)));
		}
		list.at = 0;
		list.fill(found);
		put.disabled = all.disabled = !found.length;
	}
	async function open() {
		const was = source.value;
		source.replaceChildren(...sources().map(s => new Option(s.label, s.id)), new Option('The library', 'library'));
		source.value = was;
		if (source.selectedIndex < 0) source.selectedIndex = 0;
		dialog.showModal();
		say();
		show();
		fill();
		by('bankplaces').focus();
		await library.ready();
		if (dialog.open && source.value === 'library') fill();
	}

	bank.state.watch('*', coalesce(() => { if (dialog.open) show(); }, queueMicrotask));
	by('bankmake').addEventListener('click', open);
	source.addEventListener('change', () => { say(); fill(); });
	find.addEventListener('input', fill);
	put.addEventListener('click', () => putIn(list.at));
	all.addEventListener('click', () => {
		const from = places.at, n = bank.fill(from, found.map(v => v.place()));
		say(`${n < found.length ? `The first ${n} of ${found.length} voices are` : n === 1 ? '1 voice is' : `${n} voices are`} in, from place ${from + 1}`);
		places.choose(from + n);
	});
	const move = d => { const i = places.at; bank.swap(i, i + d); places.choose(i + d); };
	up.addEventListener('click', () => move(-1));
	down.addEventListener('click', () => move(1));
	clear.addEventListener('click', () => bank.clear(places.at));
	rename.maxLength = voices.nameSize;
	rename.addEventListener('change', () => bank.rename(places.at, rename.value.trim()));
	name.addEventListener('change', () => bank.state.set('name', name.value.trim() || 'My bank'));
	undo.addEventListener('click', () => { bank.state.undo(); say(); });
	empty.addEventListener('click', () => bank.empty());
	out.addEventListener('click', save);
	by('bankclose').addEventListener('click', () => dialog.close());
	by('bankopen').addEventListener('click', async () => {
		const picked = await pickFile('.syx');
		if (!picked) return;
		let got;
		try { got = voices.read(picked.bytes); } catch (e) { return say(`${picked.name}: ${e.message}.`, true); }
		const all = got.bank ?? [got.voice];
		bank.open(all, bankName(picked.name));
		places.choose(0);
		say(`${picked.name}: ${all.length > Places ? `its first ${Places} voices of ${all.length}` : `${all.length} ${all.length === 1 ? 'voice' : 'voices'}`}, in place of what was here (Undo puts that back)`);
	});
	dialog.addEventListener('keydown', e => {
		if (e.target.tagName === 'INPUT') {
			if (e.key === 'Enter') { e.preventDefault(); if (e.target === find) putIn(list.at); else e.target.blur(); }
		} else if ((e.ctrlKey || e.metaKey) && /^[yz]$/i.test(e.key)) {	// (the bank's steps, not the edit's behind it)
			e.preventDefault();
			e.stopPropagation();
			if (e.shiftKey || e.key.toLowerCase() === 'y') bank.state.redo(); else bank.state.undo();
		} else if (e.key === 'Delete' && e.target === by('bankplaces')) bank.clear(places.at);
	});
}
