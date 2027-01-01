// remote.js: the synth on a Pi, asked over MIDI what it has: its parameters
// (whichever synth core is in its kernel), their values, and each change as it
// is made there. The messages are topi.js's (GET, READ, ASK); what is in them
// is the Pi's remote.lua's.
//
//   const synth = await connectSynth(Pi, sender, output)
//                      Pi: topi.js's piProtocol; sender: its createSender's,
//                      open. Throws if nobody there answers, or not a Pi
//                      that can (LuaMiniDexed 1.6 and older). A fourth
//                      argument, all optional: { kept, progress }. kept: an
//                      object of the page's, which holds the description's
//                      text (22 KB, 10 s over a MIDI cable): it is read again
//                      only if its hash is another. progress(done, total)
//   synth.description  what it has (remote.lua's description)
//   await synth.bank(n, i)          { bank, name, voices, banks }; i: which of the
//                      description's synths, from 1, if there are several
//   await synth.get([name, ...])    { values, texts, ranges, errors }
//   await synth.set([name, value, ...])   the same: the values they now have
//   await synth.watch(names, fn)    fn({ values, texts, ranges }): the values
//                      now, then each that changes; a name that ends with a
//                      dot is all that begin with it. In place of the last
//                      watch; [] ends it
//   synth.onLost       called with an Error if the Pi no longer answers
//   await synth.close()
//
//   parameters(description, tg, synth)   the groups one by one (ui/rows.js's spread), with each row's name for that TG
//                      (from 1). synth: the one the TG plays (its value tgN.synth), if there
//                      are several: the groups of the others are left out
//   sliderSpec(row, lists, format)  a row as slider.js's spec (a string that is
//                      one of a list, as choices); null: a text (field.js)

import { fieldOf, specOf, spread } from './ui/rows.js';

export const MostNames = 16;		// in a get or a set (remote.lua's MostPaths)
const Seconds = 10, Renew = 4000;	// a watch lasts, if it is not asked for again (ms)

export async function connectSynth(Pi, sender, output, { renew = Renew, timeout = 2000, kept = {}, progress } = {}) {
	const link = await sender.connect(output);
	let number = Math.floor(Math.random() * 0x4000);
	const page = Math.floor(Math.random() * 1e9);	// (another page may be open on the same port, and hears our answers too)
	let watched = null;		// { names, fn, numbers, timer, watcher }

	// one request, asked again once if no answer comes (it may be lost;
	// asking twice does no harm)
	async function request(what, sent = () => {}) {
		for (let tries = 0; ; tries++) {
			number = (number + 1) & 0x3FFF;
			sent(number);
			try {
				const answer = await link.request(number, { ...what, page }, timeout);
				if (answer.error) throw new Error(answer.error);
				return answer;
			} catch (e) {
				if (!e.silent || tries) throw e;
			}
		}
	}

	const synth = { onLost: () => {} };
	link.onTold = (n, answer) => { if (watched?.numbers.has(n) && (answer.page ?? page) === page) watched.fn(answer); };

	function ask(w) {
		return request({ watch: w.names, text: true, seconds: Seconds, watcher: w.watcher }, n => w.numbers.add(n));
	}
	function again(w) {
		w.timer = setTimeout(async () => {
			try {
				await ask(w);
			} catch (e) {
				if (watched === w) { watched = null; synth.onLost(e); }
				return;
			}
			if (watched === w) again(w);
		}, renew);
	}
	synth.watch = async (names, fn) => {
		clearTimeout(watched?.timer);
		// (the Pi takes a watch asked for in the same words for the last one renewed, and then tells only what
		// changes: watcher, which it reads nothing from, makes this one's words its own, after a reload too)
		const w = { names, fn, numbers: new Set(), timer: null, watcher: Math.floor(Math.random() * 1e9) };
		watched = names.length ? w : null;
		await ask(w);
		if (watched === w) again(w);
	};
	synth.get = names => request({ get: names });
	synth.set = list => request({ set: list });
	synth.bank = async (n, i) => JSON.parse(await link.text(Pi.What.bank, [n & 0x7F, (n >> 7) & 0x7F, n >> 14, ...(i ? [i] : [])]));
	synth.close = async () => {
		if (watched) await synth.watch([], () => {}).catch(() => {});
		link.close();
	};
	try {
		synth.description = JSON.parse(await link.text(Pi.What.description, [], progress, kept));
	} catch (e) {
		link.close();
		if (e.status === Pi.Status.bad_message)
			throw new Error('its LuaMiniDexed cannot say what it has (it is version 1.6 or older)');
		throw e;
	}
	return synth;
}

export const parameters = (description, tg, synth = description.core?.name) =>
	spread(description.groups.filter(g => !g.synth || g.synth === synth), tg);

export function sliderSpec(row, lists, format) {
	const list = row.list && lists[row.list];
	if (row.kind === 'string' && !list) return null;
	return { ...specOf({ ...fieldOf(row), format, ...list && { type: 'list', choices: list, shown: v => v || '-' } }), target: row.name };
}
