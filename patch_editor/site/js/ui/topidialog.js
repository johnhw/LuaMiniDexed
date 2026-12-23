// topidialog.js: the Pi over MIDI (topi.js), from a dialog: the
// performance sent (played at once, and saved there if asked) or the Pi's
// got, a script sent. The MIDI out, saving or not and where a script is
// kept are the page's, kept by the browser.
//
//   piDialog({ Pi, files, state, perfs, pickPerf })
//     Pi        topi.js's piProtocol; files: perffile.js's
//     state     the edit; perfs: the kept performances (library.js)
//     pickPerf(value, label)   puts a performance got from the Pi in the edit

import { pickFile } from '../files.js';
import { prefs } from '../util.js';

export function piDialog({ Pi, files, state, perfs, pickPerf }) {
	const dialog = document.getElementById('topidialog');
	const out = document.getElementById('topiout'), store = document.getElementById('topistore');
	const send = document.getElementById('topisend'), get = document.getElementById('topiget');
	const script = document.getElementById('topiscript'), keepIn = document.getElementById('topikeep');
	const close = document.getElementById('topiclose');
	const status = document.getElementById('topistatus');
	const sender = Pi.createSender();
	const kept = prefs('minidexed-editor-topi', { output: '', store: false, keep: '' });
	let opened = false, sending = false;
	const say = (text, bad = false) => { status.textContent = text; status.classList.toggle('bad', bad); };
	const progress = verb => (done, total) => say(`${verb}… ${Math.round(100 * done / total)}%`);
	function fill() {
		const names = sender.outputs;
		out.replaceChildren(...names.map(n => new Option(n, n)));
		if (names.includes(kept.output)) out.value = kept.output;
		else if (names.length) out.value = names.find(n => /minidexed|pi\b/i.test(n)) ?? names[0];
		send.disabled = get.disabled = script.disabled = sending || !opened || !names.length;
		out.disabled = store.disabled = keepIn.disabled = sending;
		close.disabled = sending;
		if (opened && !names.length && !sending) say('No MIDI outputs: connect the Pi (or its MIDI interface), and it is listed here.', true);
	}
	sender.onChange = fill;
	store.checked = kept.store;
	keepIn.value = kept.keep;
	store.addEventListener('change', () => { kept.store = store.checked; kept.save(); });
	keepIn.addEventListener('change', () => { kept.keep = keepIn.value; kept.save(); });
	out.addEventListener('change', () => { kept.output = out.value; kept.save(); });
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
		kept.output = out.value;
		kept.save();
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
		const text = files.text('performance', state.root);
		const size = new TextEncoder().encode(text).length;
		if (size > Pi.MaxPerformance) return say(`Not sent: the performance is too big (${Math.ceil(size / 1024)} KB; the Pi takes up to ${Pi.MaxPerformance / 1024} KB).`, true);
		const msgs = Pi.perfMessages(text, name, store.checked);
		say('Sending…');
		try {
			await sender.send(out.value, msgs, progress('Sending'));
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
					text = await sender.fetch(out.value, progress('Getting'));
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
		say(`Got “${got.value.name}” from the Pi${got.warnings.length ? ` (not valid here, the default used: ${got.warnings.join(', ')})` : ''}.${got.note && ` ${got.note}`}`, got.warnings.length > 0);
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
				await sender.send(out.value, Pi.scriptMessages(picked.bytes, name, where), progress('Sending'));
				say(`Sent: the script “${name}” is loaded on the Pi${where === 'scripts' ? ', and kept in lua/scripts (loaded at every start)'
					: where === 'library' ? ', and kept in lua/library (for the performances whose Scripts name it)' : ''}.`);
			} catch (e) {
				if (e.status === Pi.Status.store_failed) say(`The script “${name}” is loaded on the Pi, but is not kept: the Pi could not write it on its card.`, true);
				else say(`Not sent: ${e.message}.`, true);
			}
		});
	});
}
