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
//   parameters(description, tg, synth)   the groups with each row's name for that
//                      TG (from 1): [{ of, name, n, label, rows: [{ ...row,
//                      name, group }] }], one for each of a group that has a
//                      count. synth: the one the TG plays (its value tgN.synth), if there
//                      are several: the groups of the others are left out
//   sliderSpec(row, lists, format)  a row as slider.js's spec (a string that is
//                      one of a list, as choices); null: a text (field.js)

export const MostNames = 16;		// in a get or a set (remote.lua's MostPaths)
const Seconds = 10, Renew = 4000;	// a watch lasts, if it is not asked for again (ms)

export async function connectSynth(Pi, sender, output, { renew = Renew, timeout = 2000, kept = {}, progress } = {}) {
	const link = await sender.connect(output);
	let number = Math.floor(Math.random() * 0x4000);
	let watched = null;		// { names, fn, numbers, timer, watcher }

	// one request, asked again once if no answer comes (it may be lost;
	// asking twice does no harm)
	async function request(what, sent = () => {}) {
		for (let tries = 0; ; tries++) {
			number = (number + 1) & 0x3FFF;
			sent(number);
			try {
				const answer = await link.request(number, what, timeout);
				if (answer.error) throw new Error(answer.error);
				return answer;
			} catch (e) {
				if (!e.silent || tries) throw e;
			}
		}
	}

	const synth = { onLost: () => {} };
	link.onTold = (n, answer) => { if (watched?.numbers.has(n)) watched.fn(answer); };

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

export function parameters(description, tg, synth = description.core?.name) {
	const out = [];
	for (const g of description.groups) {
		if (g.synth && g.synth !== synth) continue;
		for (let n = 1; n <= (g.count ?? 1); n++) {
			const fill = s => s.replace('{tg}', tg).replace('{n}', n);
			out.push({ of: g.of, name: g.name, n: g.count ? n : 0, label: fill(g.label),
				rows: g.rows.map(r => ({ ...r, name: fill(g.prefix) + r.path,
					default: Array.isArray(r.default) ? r.default[n - 1] : r.default })) });
		}
	}
	return out;
}

const Step = 100;		// a real number's steps, if its row gives none
export function sliderSpec(row, lists, format) {
	const spec = { label: row.label, default: row.default, hint: row.doc, target: row.name, unit: row.unit };
	const list = row.list && lists[row.list];
	if (row.kind === 'bool') return { ...spec, choices: ['off', 'on'], store: 'bool' };
	if (row.kind === 'choice') return { ...spec, choices: row.names ?? row.choices.map(String), values: row.choices };
	if (list) return { ...spec, choices: list.map(s => s || '-'), values: list, expand: false };
	if (row.kind === 'string') return null;
	const step = row.step ?? (row.kind === 'number' ? 1 : row.log ? 1.05 : (row.max - row.min) / Step);
	return { ...spec, min: row.min, max: row.max, step, log: row.log, format };
}
