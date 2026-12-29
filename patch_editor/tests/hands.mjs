// A person's hands and eyes on the editor's own page (the one file that users get, or the live page), in a headless
// Chromium (browser.mjs), joined to a simulated Pi (tests/hostkernel/sim.sh) as by a MIDI interface with both cables. For the
// sock puppets (tests/personas/box.py, "./box editor") and the test tests/run-editor.sh. Nothing of the page is changed: its
// Web MIDI is a stand-in put in before its scripts, over DevTools to the simulator's UDP ports (HOST_MIDI: panel.cpp).
//
//   const h = await openHands({ browser, folder, midi })    browser: findBrowser()'s; folder: where what the page saves goes, and
//                              what it opens is; midi: HOST_MIDI's port
//   await h.act([VERB, ...])   { said, errors }: what a person would then see; what the page threw or logged since
//   await h.close()
//
//   node patch_editor/tests/hands.mjs FOLDER PORT    the same, kept open: a JSON array of words, a line to the socket
//                              editor.sock in FOLDER, is answered with act's result, as JSON; ["quit"] ends it, or three hours with none
//
// The verbs: Verbs, below. What can be seen of the page is what is visible in it, by its text: never an id, a path or a value
// that is not shown. A control's name is its label, or, where it has none (a dropdown), the one that a screen reader is told.

import dgram from 'node:dgram';
import net from 'node:net';
import { spawnSync } from 'node:child_process';
import { copyFileSync, existsSync, mkdtempSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, join, parse, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { findBrowser, startBrowser } from './browser.mjs';

const Pages = { '': 'minidexed-editor.html', live: 'minidexed-live.html' };
const Ports = { pi: 'USB MIDI Interface', keys: 'Keyboard' };		// (the MIDI devices of this person's computer)
const sleep = ms => new Promise(r => setTimeout(r, ms));

export const Verbs = `open [live]            the editor's page, or the live page, in the browser (closed, and opened again, it has what the browser kept)
look ["PART" | all]    the page as it is now; one part of it; all of it
click "NAME"           a button, a tab, a link, a choice, a line of a list; a dropdown: what it has to choose from
set "NAME" VALUE       a slider typed into, a choice made, a text written, a box ticked (on, off)
type TEXT              into what has the focus
key KEY[:SECONDS]...   z, Ctrl+Z, Enter, Escape, Left...: pressed, or held for so long; +z held down until -z
drag "NAME" DX [DY]    with the mouse, from its middle, so many pixels right and down
hover "NAME"           what the page says of it as the mouse rests on it
note NOTE[:SECONDS]    C4, F#3 or a number: a key of the MIDI keyboard at this computer; +C4 held down until -C4
file FILE | none       what to open, once the page has asked for a file
yes | no               the answer, once the page has asked a question
hear [SECONDS]         how loud the page's own sound has been in the last SECONDS (2)
shot FILE.png          a picture of the window
reload, close
NAME alone may be there more than once: "PART/NAME" is the one in that part.
As it is shown: [a button], lit or grey; <a link>; |a tab|; NAME: CHOICE ▾ a list; (the one chosen) of others; NAME 64 a slider; [x] a box.`;

// ------------------------------------------------------------------ in the page, before its scripts
function inPage(ports) {
	// Web MIDI: one interface, which the simulated Pi is on, and a keyboard. The browser asks nobody
	const port = (id, type) => Object.assign(new EventTarget(), { id, type, name: ports[id], manufacturer: '', version: '', state: 'connected', connection: 'open',
		open() { return Promise.resolve(this); }, close() { return Promise.resolve(this); } });
	const heard = (input, bytes) => {
		const e = Object.assign(new Event('midimessage'), { data: Uint8Array.from(bytes) });
		input.dispatchEvent(e);
		input.onmidimessage?.(e);
	};
	const inputs = new Map(Object.keys(ports).map(id => [id, port(id, 'input')]));
	navigator.requestMIDIAccess = async ({ sysex = false } = {}) => {
		const out = port('pi', 'output');
		out.send = data => {
			if (data[0] === 0xF0 && !sysex) throw new DOMException('System exclusive message is not allowed', 'InvalidAccessError');
			window.simMidiOut(JSON.stringify([...data]));
		};
		return Object.assign(new EventTarget(), { inputs, outputs: new Map([['pi', out]]), sysexEnabled: sysex });
	};

	// The sound: what goes to the speakers is measured too
	const peaks = [], connect = AudioNode.prototype.connect;
	AudioNode.prototype.connect = function (to, ...a) {
		if (to instanceof AudioDestinationNode) {
			const { context } = this, meter = context.createAnalyser(), block = new Float32Array(meter.fftSize = 4096);
			connect.call(this, meter);
			setInterval(() => {
				if (context.state !== 'running') return;
				meter.getFloatTimeDomainData(block);
				peaks.push([performance.now(), block.reduce((m, v) => Math.max(m, Math.abs(v)), 0)]);
				if (peaks.length > 20000) peaks.splice(0, 10000);
			}, 40);
		}
		return connect.call(this, to, ...a);
	};

	// ---- what is seen: the items, in the page's order: { part, name, text (as it is said), kind, el, at (its part, for a name: a tab's own) }
	const seen = e => e.checkVisibility({ visibilityProperty: true });
	const words = e => (e?.innerText ?? e?.textContent ?? '').replace(/\s+/g, ' ').trim();
	const own = e => [...e.childNodes].filter(n => n.nodeType === 3).map(n => n.data).join(' ').replace(/\s+/g, ' ').trim();
	const Block = 'p, li, h1, h2, h3, h4, pre, tr, .eg-caption';
	function items() {
		const out = [];
		let part = 'Top';
		const add = (kind, name, text, el, more) => out.push({ part, kind, name, text, el, ...more });
		const button = (kind, name, el, lit, more) => add(kind, name, `[${name}${lit ? ', lit' : ''}${el.disabled || el.closest('[inert]') ? ', grey' : ''}]`, el, more);
		const choices = (el, name) => {
			const cells = [...el.querySelectorAll('.cell')];
			add('slider', name, `${name}: ${cells.map(c => (c.classList.contains('on') ? `(${words(c)})` : words(c))).join(' ')}`, el, { cells });
			for (const c of cells) add('cell', words(c), '', c);
		};
		function control(e) {			// true: it was one
			const label = () => e.getAttribute('aria-label') ?? own(e.closest('label') ?? document.querySelector(`label[for="${e.id}"]`) ?? e) ?? '';
			if (e.matches('select')) add('list', label(), `${label()}: ${e.selectedOptions[0]?.text.trim() ?? ''} ▾${e.disabled ? ' (grey)' : ''}`, e);
			else if (e.matches('input[type=checkbox]')) add('check', label(), `[${e.checked ? 'x' : ' '}] ${label()}`, e);
			else if (e.matches('input, textarea')) {
				const name = words(e.parentElement.querySelector(':scope > .label')) || label();
				add('text', name, `${name}: "${e.value}"`, e);
			} else if (e.matches('.slider')) {
				const name = words(e.querySelector('.label')) || e.getAttribute('aria-label');
				const cells = e.querySelector('.cells'), pale = e.closest('[inert]') ? ' (grey)' : '';
				if (e.matches('.toggle')) button('slider', name, e, +e.getAttribute('aria-valuenow') > 0);
				else if (cells && seen(cells) && !e.matches('.squeezed')) choices(e, name);
				else add('slider', name, `${name} ${words(e.querySelector('.value'))}${e.matches('.choice') ? ' ▾' : ''}${pale}`, e);
			} else if (e.matches('[role=tab]')) {
				const name = words(e.querySelector('.top span')) || own(e.querySelector('.top') ?? e) || words(e), voice = words(e.querySelector('.voice'));
				add('tab', name, `|${name}${voice && ` · ${voice}`}${e.classList.contains('on') ? ', shown' : ''}|`, e);
				for (const b of e.querySelectorAll('button')) button('button', words(b), b, b.classList.contains('lit'), { at: name });
			} else if (e.matches('button, [role=button]')) button('button', words(e), e, e.matches('.on, .lit, [aria-pressed=true]'));
			else if (e.matches('a[href]')) add('link', words(e), `<${words(e)}>`, e);
			else if (e.matches('[role=option], ul.menu li')) add('option', words(e), `- ${words(e)}${e.matches('.on, .hi, [aria-selected=true]') ? ' <' : ''}`, e);
			else if (e.matches('svg')) {
				const name = e.getAttribute('aria-label') ?? '';
				if (name) add('drawing', name, `(a drawing: ${name})`, e);
				for (const g of e.querySelectorAll('[role=slider]')) add('handle', g.getAttribute('aria-label'), '', g);
			} else return false;
			return true;
		}
		function walk(e) {
			if (!seen(e) || e.matches('script, style, .tip, .field > .label')) return;
			const was = part;
			if (e.matches('.group')) part = words(e.querySelector('.title h2'));
			else if (e.matches('dialog')) part = words(e.querySelector('h2'));
			else if (e.matches('.tghead')) part = words(e.querySelector('.title'));
			else if (e.matches('nav')) part = 'Tabs';
			else if (e.matches('ul.menu')) part = 'Menu';
			else if (e.matches('h1, h2, h3') && !e.closest('header, .group, dialog')) { part = words(e); return; }	// (the Help's: until the next)
			else if (e.matches('.group h2, dialog h2')) return;
			if (control(e)) return void (part = was);
			// (a paragraph with no control in it but links: whole)
			if (e.matches(Block) && !e.querySelector('button, input, select, .slider')) {
				if (words(e)) add('words', '', words(e), e);
				for (const a of e.querySelectorAll('a[href]')) if (seen(a)) add('link', words(a), '', a);
				return void (part = was);
			}
			for (const n of e.childNodes) {
				if (n.nodeType === 1) walk(n);
				else if (n.nodeType === 3 && n.data.trim() && !e.querySelector('select, input')) add('words', '', n.data.replace(/\s+/g, ' ').trim(), e);
			}
			if (e.matches('.group, dialog, .tghead, nav, ul.menu, header')) part = was;
			if (e.matches('main > section')) part = 'Top';
		}
		// (a dialog over the page: nothing else can be reached)
		walk(document.querySelector('dialog:modal') ?? document.body);
		return out;
	}
	const plain = s => s.toLowerCase().replace(/[…▾]/g, '').replace(/\s+/g, ' ').trim();
	let found = null;
	window.simHands = {
		heard: bytes => heard(inputs.get('pi'), bytes),
		key: bytes => heard(inputs.get('keys'), bytes),
		loudest: ms => peaks.filter(([t]) => t > performance.now() - ms).reduce((m, [, v]) => Math.max(m, v), 0),
		ready: () => document.readyState === 'complete' && !document.getElementById('mdx-wait') && getComputedStyle(document.body).visibility === 'visible'
			&& !!document.querySelector('header') && (!!window.editor || 'live' in window),
		view: () => ({ modal: !!document.querySelector('dialog:modal'), items: items().filter(i => i.text).map(({ part, text }) => [part, text]),
			busy: [...document.querySelectorAll('[role=status]')].some(e => seen(e) && /…( \d+%)?$/.test(words(e))) }),
		// the one item of these kinds that WHAT names: { kind, cells, on }, its element kept; or { why }
		find(what, kinds) {
			const all = items().filter(i => i.name && kinds.includes(i.kind));
			const parts = new Set(items().flatMap(i => [i.part, i.at ?? i.part].map(plain)));
			const cut = [...what.matchAll(/\//g)].map(m => m.index).find(i => parts.has(plain(what.slice(0, i))));
			const inPart = cut === undefined ? all : all.filter(i => plain(i.at ?? i.part) === plain(what.slice(0, cut)));
			const name = plain(cut === undefined ? what : what.slice(cut + 1));
			const least = kinds.map(k => inPart.filter(i => i.kind === k));	// (the kinds in their order: a button before a slider's choice)
			let some = inPart.filter(i => plain(i.name) === name && i.kind !== 'cell');
			if (!some.length) some = least.flat().filter(i => plain(i.name) === name);
			if (!some.length) some = inPart.filter(i => i.kind !== 'cell' && plain(i.name).includes(name));
			if (!some.length) return { why: `there is no "${what}" to be seen here` };
			if (some.length > 1) return { why: `there are ${some.length}: ${some.slice(0, 12).map(i => `"${i.at ?? i.part}/${i.name}"`).join(', ')}${some.length > 12 ? '...' : ''}` };
			const { el, kind, cells } = some[0];
			found = el;
			const b = (el.scrollIntoView({ block: 'center' }), el.getBoundingClientRect());
			const over = document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2);
			if (!el.closest('[inert]') && over && !el.contains(over) && !over.contains(el)) return { why: `"${what}" has something over it` };
			return { kind, name: some[0].name, grey: !!(el.disabled || el.closest('[inert]')), on: el.checked ?? +el.getAttribute('aria-valuenow') > 0,
				choice: el.matches('.choice'), toggle: el.matches('.toggle'), cells: cells?.map(words), options: kind === 'list' ? [...el.options].map(o => o.text.trim()) : undefined };
		},
		get el() { return found; },
		tip: () => words([...document.querySelectorAll('.tip')].find(seen)) || found.closest('[title]')?.title || '',
		choose(n) { found.selectedIndex = n; for (const e of ['input', 'change']) found.dispatchEvent(new Event(e, { bubbles: true })); },
	};
}

// ------------------------------------------------------------------ the page as text
const Width = 140;
function lines(list) {			// [[part, text], ...]
	const out = [];
	let part = null, line = '';
	const end = () => { if (line) out.push(`  ${line}`); line = ''; };
	for (const [p, text] of list) {
		if (p !== part) { end(); out.push(part = p); }
		if (line && line.length + text.length > Width) end();
		line += (line && '   ') + text;
	}
	end();
	return out.join('\n');
}
const same = (a, b) => a.toLowerCase().replace('…', '').trim() === b.toLowerCase().replace('…', '').trim();

function told({ items, modal }, part = '') {
	if (part) {
		const some = part === 'all' ? items : items.filter(([p]) => same(p, part));
		return some.length ? lines(some) : `(there is no part "${part}" to be seen: ${[...new Set(items.map(([p]) => p))].join(', ')})`;
	}
	// (the frame of the page; the cards of the tab by name)
	const frame = ([p]) => modal || /^(top|tabs|menu|tg \d+)$/i.test(p);
	const cards = [...new Set(items.filter(i => !frame(i)).map(([p]) => p))];
	return `${lines(items.filter(frame))}${cards.length ? `\nParts, to look at one by one (look "${cards[0]}"):\n  ${cards.join(', ')}` : ''}`;
}

const Nothing = '(nothing that can be seen changed)';
// What of the page is another than it was: or all of it, if that is much
function changed(was, now) {
	const before = new Map();
	for (const i of was.items) before.set(i.join('\n'), (before.get(i.join('\n')) ?? 0) + 1);
	const fresh = now.items.filter(i => { const k = i.join('\n'), n = before.get(k) ?? 0; before.set(k, n - 1); return n <= 0; });
	if (was.modal !== now.modal || fresh.length > 40) return told(now);
	return fresh.length ? `Changed:\n${lines(fresh)}` : Nothing;
}

// ------------------------------------------------------------------ MIDI, as it comes off the wire: whole messages
function parser(message) {
	let got = [];
	const length = s => (s >= 0xF0 ? { 0xF1: 2, 0xF2: 3, 0xF3: 2 }[s] ?? 1 : s >> 4 === 0xC || s >> 4 === 0xD ? 2 : 3);
	return bytes => {
		for (const b of bytes) {
			if (b >= 0xF8) { message([b]); continue; }
			if (b >= 0x80 && b !== 0xF7) got = [];
			got.push(b);
			if (got[0] === 0xF0 ? b === 0xF7 : got[0] >= 0x80 && got.length === length(got[0])) {
				message(got);
				got = got[0] < 0xF0 ? [got[0]] : [];		// (running status)
			}
		}
	};
}

const Notes = 'C C# D D# E F F# G G# A A# B'.split(' ');
function noteOf(text) {
	const m = /^([A-G]#?)(-?\d)$/i.exec(text), n = m ? Notes.indexOf(m[1].toUpperCase()) + 12 * (+m[2] + 1) : /^\d+$/.test(text) ? +text : -1;
	if (!(n >= 0 && n < 128)) throw new Refused(`"${text}": a note, as C4, F#3 or a number from 0 to 127`);
	return n;
}
const Keys = { Space: [' ', 32], Enter: ['Enter', 13], Tab: ['Tab', 9], Escape: ['Escape', 27], Backspace: ['Backspace', 8], Delete: ['Delete', 46],
	Left: ['ArrowLeft', 37], Up: ['ArrowUp', 38], Right: ['ArrowRight', 39], Down: ['ArrowDown', 40], Home: ['Home', 36], End: ['End', 35], PageUp: ['PageUp', 33], PageDown: ['PageDown', 34] };
const Signs = { ',': ['Comma', 188], '.': ['Period', 190], '/': ['Slash', 191], ';': ['Semicolon', 186], '[': ['BracketLeft', 219], ']': ['BracketRight', 221], '=': ['Equal', 187], '-': ['Minus', 189] };
function keyOf(text) {
	const [, mods, name] = /^((?:(?:Ctrl|Shift|Alt)\+)*)(.+)$/i.exec(text), named = Object.keys(Keys).find(k => k.toLowerCase() === name.toLowerCase());
	const modifiers = (/alt/i.test(mods) ? 1 : 0) + (/ctrl/i.test(mods) ? 2 : 0) + (/shift/i.test(mods) ? 8 : 0);
	if (named) {
		const [key, windowsVirtualKeyCode] = Keys[named];
		return { key, code: named === 'Space' ? 'Space' : key, windowsVirtualKeyCode, modifiers, text: { Space: ' ', Enter: '\r' }[named] };
	}
	if (name.length !== 1) throw new Refused(`"${text}": no such key (${Object.keys(Keys).join(', ')}, or a character)`);
	const up = name.toUpperCase(), [code, vk] = Signs[name] ?? [/\d/.test(name) ? `Digit${name}` : `Key${up}`, up.charCodeAt(0)];
	return { key: modifiers & 8 ? up : name, code, windowsVirtualKeyCode: vk, modifiers, text: modifiers & 3 ? undefined : name };
}
const secondsOf = (text, most = 60) => {
	if (!/^\d+(\.\d+)?$/.test(text) || +text > most) throw new Refused(`"${text}": seconds, from 0 to ${most}`);
	return +text * 1000;
};
class Refused extends Error {}		// (what the person did cannot be done: said, and nothing is wrong)

// ------------------------------------------------------------------ the hands
export async function openHands({ browser, folder, midi }) {
	const site = mkdtempSync(`${tmpdir()}/editor-hands-`);
	const saved = [];
	const made = spawnSync('python3', [fileURLToPath(new URL('../../tools/editor-single.py', import.meta.url)), fileURLToPath(new URL('../site', import.meta.url)), site], { encoding: 'utf8' });
	if (made.status !== 0) throw new Error(made.stderr);
	const udp = dgram.createSocket('udp4');
	await new Promise((done, no) => { udp.once('error', no); udp.bind(midi + 1, '127.0.0.1', done); });
	const b = await startBrowser(browser);
	// (a name that is taken gets a number, as a browser's downloads do)
	await b.downloads(site, name => {
		const { name: stem, ext } = parse(name);
		let to = name;
		for (let n = 1; existsSync(join(folder, to)); n++) to = `${stem} (${n})${ext}`;
		copyFileSync(join(site, name), join(folder, to));
		rmSync(join(site, name));
		saved.push(to);
	});
	let p = null, last = null, asked = null, wants = null;		// (asked: a question open; wants: a file is)
	const waiting = new Set();
	const question = () => (asked ? Promise.resolve(null) : new Promise(r => waiting.add(r)));	// (null as soon as one is open: the page stands still)
	const incoming = parser(bytes => p?.eval(`window.simHands?.heard(${JSON.stringify(bytes)})`).catch(() => {}));
	udp.on('message', incoming);

	const view = () => p.eval('simHands.view()');
	// The page once it has kept still for 0.3 s, and says of nothing that it is under way: 20 s at most. A question open ends it
	async function settled() {
		let before = null, still = 0, now = last;
		for (const end = Date.now() + 20000; Date.now() < end && still < 3 && !asked;) {
			await sleep(100);
			now = await Promise.race([view().catch(() => null), question(), sleep(5000).then(() => null)]);
			const is = now && !now.busy ? JSON.stringify(now) : null;
			still = is && is === before ? still + 1 : 0;
			before = is;
		}
		return now ?? last;
	}
	async function find(what, kinds) {
		const got = await p.eval(`simHands.find(${JSON.stringify(what ?? '')}, ${JSON.stringify(kinds)})`);
		if (got.why) throw new Refused(got.why);
		return got;
	}
	const El = 'simHands.el';
	const keyDown = k => p.ask('Input.dispatchKeyEvent', { type: k.text ? 'keyDown' : 'rawKeyDown', ...k });
	const keyUp = k => p.ask('Input.dispatchKeyEvent', { type: 'keyUp', ...k, text: undefined });
	const press = async (k, ms = 30) => { await keyDown(k); await sleep(ms); await keyUp(k); };
	const write = async (text, end) => {
		await p.ask('Input.insertText', { text });
		if (end) await press(keyOf(end));
	};
	const pick = (options, value) => {
		const n = options.findIndex(o => same(o, value)), some = options.filter(o => o.toLowerCase().includes(value.toLowerCase()));
		if (n >= 0) return n;
		if (some.length === 1) return options.indexOf(some[0]);
		throw new Refused(`there is no "${value}": it has ${options.map(o => `"${o}"`).join(', ')}`);
	};

	const does = {
		async click(what) {
			const f = await find(what, ['button', 'tab', 'link', 'option', 'check', 'list', 'slider', 'text', 'cell']);
			if (f.kind === 'list') return `It has: ${f.options.map(o => `"${o}"`).join(', ')}\n(set "${f.name}" "..." takes one)`;
			await p.click(El);
			if (f.kind === 'slider' && !f.choice) await sleep(300);		// (it waits for a second click)
			if (f.grey) return '(it is grey: nothing happens)';
		},
		async set(what, value) {
			if (value === undefined) throw new Refused('set "NAME" VALUE');
			const f = await find(what, ['slider', 'list', 'text', 'check']);
			if (f.grey) return '(it is grey: nothing happens)';
			if (f.kind === 'list') return void await p.eval(`simHands.choose(${pick(f.options, value)})`);
			if (f.kind === 'check' || f.toggle) {
				if (!/^(on|off)$/i.test(value)) throw new Refused('on, or off');
				if (f.on !== /on/i.test(value)) await p.click(El);
				return;
			}
			if (f.cells) return void await p.click(`${El}.querySelectorAll('.cell')[${pick(f.cells, value)}]`);
			await p.click(El);
			if (f.choice) {
				const options = await p.eval(`[...document.querySelectorAll('ul.menu li')].map(e => e.textContent)`);
				let n;
				try { n = pick(options, value); } catch (e) { await press(keyOf('Escape')); throw e; }
				return void await p.click(`document.querySelectorAll('ul.menu li')[${n}]`);
			}
			if (f.kind === 'text') {
				await press({ ...keyOf('Ctrl+a'), commands: ['selectAll'] });
				return void await write(value, 'Enter');
			}
			await sleep(300);
			await write(value, 'Enter');
			const why = await p.eval(`document.querySelector('.slider input.bad')?.title`);
			if (why) { await press(keyOf('Escape')); return `(it does not take that: ${why})`; }
		},
		type: async (...text) => write(text.join(' ')),
		async key(...keys) {
			for (const k of keys) {
				if (/^[+-]./.test(k)) { await (k[0] === '+' ? keyDown : keyUp)(keyOf(k.slice(1))); continue; }
				const [, name, time] = /^(.+?)(?::([\d.]+))?$/.exec(k);
				await press(keyOf(name), time === undefined ? 30 : secondsOf(time));
			}
		},
		async drag(what, dx, dy = '0') {
			if (![dx, dy].every(d => /^-?\d+$/.test(d ?? ''))) throw new Refused('drag "NAME" DX [DY]: pixels');
			await find(what, ['handle', 'slider']);
			await p.drag(El, +dx, +dy);
		},
		async note(text = '') {
			const held = /^[+-]./.test(text) ? text[0] : '', [name, time = '0.5'] = text.slice(held.length).split(':'), n = noteOf(name), ms = secondsOf(time);
			if (held !== '-') await p.eval(`simHands.key([0x90, ${n}, 100])`);
			if (!held) await sleep(ms);
			if (held !== '+') await p.eval(`simHands.key([0x80, ${n}, 64])`);
		},
		async file(name) {
			if (!wants) throw new Refused('the page has asked for no file');
			const path = name === 'none' ? null : mine(name);
			if (path && !existsSync(path)) throw new Refused(`there is no file ${name} in this folder`);
			const { backendNodeId } = wants;
			wants = null;
			if (path) await p.ask('DOM.setFileInputFiles', { files: [path], backendNodeId });
		},
		reload: async () => p.load(await p.eval('location.href')),
	};
	const mine = name => {
		if (!name || basename(name) !== name) throw new Refused('a file in this folder, with no path');
		return join(resolve(folder), name);
	};
	const loud = async ms => {
		const v = await p.eval(`simHands.loudest(${ms})`);
		return v < 0.0001 ? 'silence.' : `sound, at its loudest ${Math.round(-20 * Math.log10(Math.min(1, v)))} dB below full scale.`;
	};

	async function open(which = '') {
		if (!(which in Pages)) throw new Refused('open, or open live');
		const url = `file://${site}/${Pages[which]}`;
		if (p) await p.load(url);
		else {
			p = await b.page(url, { before: `(${inPage})(${JSON.stringify(Ports)})`, ready: 'simHands.ready()' });
			p.on['Runtime.bindingCalled'] = ({ name, payload }) => { if (name === 'simMidiOut') udp.send(Uint8Array.from(JSON.parse(payload)), midi, '127.0.0.1'); };
			p.on['Page.javascriptDialogOpening'] = d => { asked = d; for (const f of waiting) f(null); waiting.clear(); };
			p.on['Page.fileChooserOpened'] = f => { wants = f; };
			await p.ask('Runtime.addBinding', { name: 'simMidiOut' });
			await p.ask('Page.setInterceptFileChooserDialog', { enabled: true });
		}
		last = await settled();
		return told(last);
	}

	async function verb([what, ...a]) {
		if (what === 'open') return open(...a);
		if (what === 'close') { await p?.close(); p = asked = wants = null; return 'The page is closed.'; }
		if (!p) throw new Refused('the page is not open (open, or open live)');
		if (asked && !(asked.type === 'alert' || what === 'yes' || what === 'no')) throw new Refused('the page waits for the answer to its question: yes, or no');
		if (wants && what !== 'file') throw new Refused('the window that asks for a file is open: file FILE, or file none');
		if (what === 'look') return told(last = await settled(), a.join(' '));
		if (what === 'hear') return `The page: ${await loud(a[0] ? secondsOf(a[0], 600) : 2000)}`;
		if (what === 'shot') { writeFileSync(mine(a[0]), await p.shot()); return `A picture: ${a[0]}`; }
		if (what === 'hover') {
			await find(a.join(' '), ['button', 'tab', 'link', 'check', 'list', 'slider', 'text', 'drawing', 'handle', 'option']);
			const [x, y] = await p.place(El);
			for (const by of [3, 0]) await p.ask('Input.dispatchMouseEvent', { type: 'mouseMoved', x: x + by, y });
			await sleep(750);
			return await p.eval('simHands.tip()') || '(nothing)';
		}
		const answers = what === 'yes' || what === 'no';
		if (answers && !asked) throw new Refused('the page has asked nothing');
		if (!answers && !does[what]) throw new Refused(`what is "${what}"?\n${Verbs}`);
		const was = last = answers ? last : await view(), from = Date.now();
		if (answers) { asked = null; await p.ask('Page.handleJavaScriptDialog', { accept: what === 'yes' }); }
		// (a question stops the page, and what was asked of it, until it is answered)
		const said = answers ? '' : await Promise.race([does[what](...a), question()]);
		const alerts = [];
		let now;
		for (;;) {		// (what it only says is read, and agreed to)
			now = await settled();
			if (asked?.type !== 'alert') break;
			alerts.push(`The page says: ${asked.message}`);
			asked = null;
			await p.ask('Page.handleJavaScriptDialog', { accept: true });
		}
		last = now;
		const out = [said, ...alerts];
		if (asked) out.push(`The page asks: ${asked.message}\n(yes, or no)`);
		else if (wants) out.push('A window opens: which file? (file FILE, or file none)');
		else if (!said) { const seen = changed(was, now); if (seen !== Nothing || !saved.length) out.push(seen); }
		if (saved.length) out.push(`The browser saved ${saved.splice(0).join(', ')} in this folder.`);
		if (!asked && ['key', 'note', 'click', 'type'].includes(what)) {
			const heard = await loud(Date.now() - from);
			if (heard !== 'silence.' || what === 'note') out.push(`Meanwhile, the page: ${heard}`);
		}
		return out.filter(Boolean).join('\n');
	}
	return {
		act: async words => {
			let said;
			try { said = await verb(words); } catch (e) {
				if (!(e instanceof Refused)) throw e;
				said = `editor: ${e.message}`;
			}
			return { said, errors: p?.errors.splice(0) ?? [] };
		},
		get page() { return p; },
		async close() { udp.close(); await b.close(); rmSync(site, { recursive: true, force: true }); },
	};
}

// ------------------------------------------------------------------ kept open, for commands
if (process.argv[1] === fileURLToPath(import.meta.url)) {
	const [folder, port] = process.argv.slice(2);
	const browser = findBrowser();
	if (!browser) { console.log('no Chromium on this computer ($CHROME says where one is), or a Node before 22'); process.exit(77); }
	process.chdir(folder);			// (a socket's path has 107 characters at most)
	rmSync('editor.sock', { force: true });
	const h = await openHands({ browser, folder: '.', midi: +port });
	const end = async () => { rmSync('editor.sock', { force: true }); await h.close(); process.exit(0); };
	let idle = null, turn = Promise.resolve();
	const wait = () => { clearTimeout(idle); idle = setTimeout(end, 3 * 3600e3); };
	wait();
	process.on('SIGTERM', end);
	net.createServer(c => {
		let line = '';
		c.on('error', () => {});
		c.on('data', d => {
			line += d;
			if (!line.endsWith('\n')) return;
			wait();
			turn = turn.then(async () => {
				const words = JSON.parse(line);
				if (words[0] === 'quit') { c.end('{}\n'); return end(); }
				const got = await h.act(words).catch(e => ({ said: `editor: it failed: ${e.message}`, errors: [e.stack] }));
				c.end(`${JSON.stringify(got)}\n`);
			});
		});
	}).listen('editor.sock');
}
