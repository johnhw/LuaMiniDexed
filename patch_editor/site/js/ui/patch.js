// The patch selector: a bank, and a voice of it, to put in a TG. Picking
// one sets the TG's voice to it (one undo step). The banks are the ROM's
// and those loaded (DX7 files), not the edit's; a loaded one has "Remove
// NAME" at the end of the bank list.
//
// The voice a pick replaces is kept first (library.js), unless a bank or
// the kept list has it already: the kept voices are listed after the
// bank's, with every bank, so they can be picked back. × forgets the kept
// voice picked.
//
//   patchSelector(banks, kept, state, root) -> element
//     banks   the banks (library.js's createBanks)
//     kept    the kept voices (a library.js list, shared by the TGs)
//     root    the TG's voice (tg.N.voice_data)
//     state   a scope (state.js), if the selector may be taken away
//   pickVoice(banks, kept, state, root, voice, label)   the same pick,
//     for others (an import)
//
// The selector shows the voice the TG has: the bank's or the kept voice
// it equals, or, if none, the label it would be kept with. A 'bank' event
// (detail: the bank's index) on the element shows that bank's voices
// (a bank just loaded).

import { setTree } from '../library.js';
import { coalesce, leafCache, leaves, sameLeaves } from '../util.js';

export function pickVoice(banks, kept, state, root, voice, label) {
	const now = state.get(root);
	kept.keep(now, now?.name, banks.voices());
	state.begin(label);
	setTree(state, root, structuredClone(voice));
	state.end();
}

export function patchSelector(banks, kept, state, root) {
	const el = document.createElement('div');
	el.className = 'patch';
	const bank = document.createElement('select');
	bank.setAttribute('aria-label', 'Bank');
	const voice = document.createElement('select');
	voice.setAttribute('aria-label', 'Voice');
	const forget = document.createElement('button');
	forget.className = 'forget';
	forget.textContent = '×';
	el.append(bank, voice, forget);
	const remove = new Option('', 'remove');
	function fillBanks(b) {
		bank.replaceChildren(...banks.list.map((x, i) => new Option(x.name, i)));
		if (banks.removable(b)) {
			remove.textContent = `Remove ${banks.list[b].name}`;
			bank.append(remove);
		}
		bank.value = b;
	}

	const current = new Option('', 'current');
	let shown = 0;			// the bank shown
	function fill(b) {
		shown = b;
		fillBanks(b);
		voice.replaceChildren(current, ...banks.list[b].voices.map((v, i) =>
			new Option(`${String(i + 1).padStart(2)}  ${v.name}`, i)));
		if (!kept.entries.length) return;
		const group = document.createElement('optgroup');
		group.label = 'Kept';
		group.append(...kept.entries.map((e, i) => new Option(e.label, `k${i}`)));
		voice.append(group);
	}
	// follow: show the bank of the voice (it changed), not the one shown
	const leavesOf = leafCache();		// (a bank's voices are not changed)
	function sync(follow = true) {
		const now = state.get(root), mine = leaves(now);
		let at = null;
		for (const b of [shown, ...banks.list.keys()]) {
			const i = banks.list[b].voices.findIndex(v => sameLeaves(leavesOf(v), mine));
			if (i >= 0) { at = [b, i]; break; }
		}
		if (at && follow && shown !== at[0]) fill(at[0]);
		const here = at && at[0] === shown;
		const k = at ? -1 : kept.find(now);
		current.hidden = here || k >= 0;
		current.textContent = at ? `${banks.list[at[0]].name}: ${at[1] + 1}  ${now.name}` : kept.label(now, now?.name);
		voice.value = here ? at[1] : k >= 0 ? `k${k}` : 'current';
		forget.disabled = k < 0;
		forget.title = k < 0 ? 'Forgets a kept voice, once picked' : `Forget the kept voice ${kept.entries[k].label}`;
	}
	const show = b => { fill(b); sync(false); };
	bank.addEventListener('change', () => {
		if (bank.value !== 'remove') return show(+bank.value);
		const name = banks.list[shown].name;
		bank.value = shown;
		if (confirm(`Remove the bank ${name} from the list? (Its voices in the TGs stay.)`)) banks.remove(shown);
	});
	el.addEventListener('bank', e => { show(e.detail); voice.focus(); });
	voice.addEventListener('change', () => {
		const v = voice.value;
		if (v === 'current') return;
		const e = v.startsWith('k') ? kept.entries[+v.slice(1)] : null;
		const picked = e ? e.value : banks.list[shown].voices[+v];
		pickVoice(banks, kept, state, root, picked, `voice: ${e ? e.label : picked.name}`);
	});
	forget.addEventListener('click', () => {
		const k = kept.find(state.get(root));
		if (k >= 0) kept.remove(k);
	});

	fill(0);
	const later = coalesce(sync, requestAnimationFrame);
	state.watch('*', (v, path) => {
		if (path === root || path.startsWith(`${root}.`)) later();
	});
	const stops = [kept.watch(() => { fill(shown); sync(false); }),
		banks.watch(() => { fill(shown < banks.list.length ? shown : 0); sync(false); })];
	for (const stop of stops) state.also?.(stop);
	sync();
	return el;
}
