// The patch selector: a bank, and a voice of it, to put in a TG. Picking
// one sets the TG's voice to it (one undo step). The banks are the
// session's (the ROM now; DX7 banks loaded later), not the edit's.
//
// The voice a pick replaces is kept first (library.js), unless a bank or
// the kept list has it already: the kept voices are listed after the
// bank's, with every bank, so they can be picked back. × forgets the kept
// voice picked.
//
//   patchSelector(banks, kept, state, root) -> element
//     banks   [{ name, voices: [voice table, ...] }, ...]
//     kept    the kept voices (a library.js list, shared by the TGs)
//     root    the TG's voice (tg.N.voice_data)
//   pickVoice(banks, kept, state, root, voice, label)   the same pick,
//     for others (an import)
//
// The selector shows the voice the TG has: the bank's or the kept voice
// it equals, or, if none, the label it would be kept with.

import { equal, setTree } from '../library.js';

export { setTree };

const voicesOf = banks => banks.flatMap(b => b.voices);

export function pickVoice(banks, kept, state, root, voice, label) {
	const now = state.get(root);
	kept.keep(now, now?.name, voicesOf(banks));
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
	bank.append(...banks.map((b, i) => new Option(b.name, i)));

	const current = new Option('', 'current');
	function fill(b) {
		voice.replaceChildren(current, ...banks[b].voices.map((v, i) =>
			new Option(`${String(i + 1).padStart(2)}  ${v.name}`, i)));
		if (!kept.entries.length) return;
		const group = document.createElement('optgroup');
		group.label = 'Kept';
		group.append(...kept.entries.map((e, i) => new Option(e.label, `k${i}`)));
		voice.append(group);
	}
	function sync() {
		const now = state.get(root);
		let at = null;
		for (const [b, { voices }] of banks.entries()) {
			const i = voices.findIndex(v => equal(v, now));
			if (i >= 0) { at = [b, i]; break; }
		}
		if (at && +bank.value !== at[0]) { bank.value = at[0]; fill(at[0]); }
		const k = at ? -1 : kept.find(now);
		current.hidden = at !== null || k >= 0;
		current.textContent = kept.label(now, now?.name);
		voice.value = at ? at[1] : k >= 0 ? `k${k}` : 'current';
		forget.disabled = k < 0;
		forget.title = k < 0 ? 'Forgets a kept voice, once picked' : `Forget the kept voice ${kept.entries[k].label}`;
	}
	bank.addEventListener('change', () => { fill(+bank.value); sync(); });
	voice.addEventListener('change', () => {
		const v = voice.value;
		if (v === 'current') return;
		const e = v.startsWith('k') ? kept.entries[+v.slice(1)] : null;
		const picked = e ? e.value : banks[+bank.value].voices[+v];
		pickVoice(banks, kept, state, root, picked, `voice: ${e ? e.label : picked.name}`);
	});
	forget.addEventListener('click', () => {
		const k = kept.find(state.get(root));
		if (k >= 0) kept.remove(k);
	});

	fill(0);
	let queued = false;
	const later = () => {
		if (queued) return;
		queued = true;
		requestAnimationFrame(() => { queued = false; sync(); });
	};
	state.watch('*', (v, path) => {
		if (path === root || path.startsWith(`${root}.`)) later();
	});
	kept.watch(() => { fill(+bank.value); later(); });
	sync();
	return el;
}
