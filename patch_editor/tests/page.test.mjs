// The page itself (site/index.html) in a headless Chromium, if this computer has one (browser.mjs): a TG's synth chosen
// from the dropdown, each one's controls, voices and undo, and the edit kept over a reload. Nothing may be thrown, or
// logged as an error, on the way.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { createServer } from 'node:http';
import { readFileSync } from 'node:fs';
import { findBrowser, startBrowser } from './browser.mjs';

const Types = { html: 'text/html', js: 'text/javascript', mjs: 'text/javascript', json: 'application/json', wasm: 'application/wasm', css: 'text/css' };
const site = new URL('../site/', import.meta.url), cores = JSON.parse(readFileSync(new URL('schema.json', site), 'utf8')).cores;
const path = findBrowser();

// (in the page) the part of TG 1's tab that is shown, and what a person does with it
const Tools = `
	window.T = {
		tab: () => document.querySelector('.tabwrap:not([hidden])'),
		wait: () => new Promise(r => setTimeout(() => requestAnimationFrame(() => setTimeout(r, 0)), 0)),
		async pick(select, value) { select.value = value; select.dispatchEvent(new Event('change')); await T.wait(); await T.wait(); },
		synth: () => T.tab().querySelector('.synthpick select'),
		control: p => T.tab().querySelector('[data-path="tg.0.voice_data.' + p + '"]') ?? T.tab().querySelector('[data-path="tg.0.' + T.synth().value + '.' + p + '"]'),
		name: () => document.querySelector('.tablabel.on .voice').textContent,
		voice: () => JSON.stringify(Object.entries(editor.state.get('tg.0.voice_data')).filter(([, v]) => v !== undefined).sort(([a], [b]) => (a < b ? -1 : 1))),
	};`;

// the site on a port of this computer; fetched: a list, which gets what is asked for
async function serve(fetched) {
	const server = createServer((q, a) => {
		fetched.push(q.url);
		const file = new URL(q.url.split('?')[0].slice(1) || 'index.html', site);
		try {
			const bytes = readFileSync(file);
			a.setHeader('Content-Type', Types[file.pathname.split('.').at(-1)] ?? 'application/octet-stream');
			a.end(bytes);
		} catch { a.statusCode = 404; a.end(); }
	});
	await new Promise(r => server.listen(0, '127.0.0.1', r));
	return { url: `http://127.0.0.1:${server.address().port}/index.html`, close: () => server.close() };
}
const skip = !path && 'no Chromium on this computer ($CHROME says where one is), or a Node before 22';

// (every synth's page in turn: half a minute by itself, twice that beside other tests. The limit is for one that hangs)
test('the page: the synth of a TG, its voice and its controls', { skip, timeout: 180000 }, async () => {
	const fetched = [];
	const server = await serve(fetched);
	const { url } = server, b = await startBrowser(path);
	try {
		const p = await b.page(url);
		await p.eval(Tools);
		assert.deepEqual(await p.eval('[...T.synth().options].map(o => o.value)'), ['dexed', ...cores]);
		assert.equal(await p.eval('T.synth().value'), 'dexed');
		const dx7 = await p.eval('T.voice()'), first = await p.eval('T.name()');
		for (const name of cores) {
			// (what only it needs is not fetched before a TG plays it)
			const { code } = JSON.parse(readFileSync(new URL(`cores/${name}.json`, site), 'utf8'));
			const files = Object.values((code && (await import(new URL(`cores/${name}.js`, site))).lists) ?? {}).flatMap(l => l.file ?? []);
			assert.deepEqual(fetched.filter(f => files.some(x => f.endsWith(x))), []);
			await p.eval(`T.pick(T.synth(), '${name}')`);
			const paths = await p.eval(`editor.cores.list.find(c => c.Name === '${name}').names`);
			assert.deepEqual(await p.eval(`${JSON.stringify(paths)}.filter(x => !T.control(x))`), [], `${name}: a control for each parameter`);
			assert.deepEqual(await p.eval('[...T.tab().querySelectorAll(".unknown, .area-ops, .area-other")].length'), 0);
			assert.deepEqual(await p.eval(`['Library…', 'Export voice…'].map(x => [...T.tab().querySelectorAll('.tgbar button')].find(e => e.textContent === x).hidden)`), [true, true]);
			// each factory voice, by the picker
			const voices = JSON.parse(readFileSync(new URL(`cores/${name}.json`, site), 'utf8')).banks[0].voices;
			for (const [i, v] of voices.entries()) {
				await p.eval(`T.pick(T.tab().querySelectorAll('.patch select')[1], '${i}')`);
				assert.equal(await p.eval('T.name()'), v.name);
			}
			// what its text names and is not here: said, and kept; and what it waits for is got ready
			const { listed, routes } = await p.eval(`(() => { const c = editor.cores.list.find(c => c.Name === '${name}');
				return { listed: c.names.find(x => c.panel({ groups: [] }).schema.sections.voice.get(x)?.type === 'list'), routes: c.routes.length }; })()`);
			if (listed) {
				await p.eval(`new Promise((r, no) => { const t = Date.now(), look = () => (editor.preparing.get('0')?.state === 'ready' ? r() : Date.now() - t > 10000 ? no(new Error('not ready')) : setTimeout(look, 50)); look(); })`);
				await p.eval(`editor.state.set('tg.0.voice_data.${listed}', 'mine/some_sound.x'), T.wait()`);
				for (const f of files) assert.equal(fetched.filter(x => x.endsWith(f)).length, 1, f);
				assert.deepEqual(await p.eval(`[T.control('${listed}').textContent.includes('some sound'), T.control('${listed}').closest('.listed').querySelector('.listnote').textContent.includes('not here')]`), [true, true]);
				await p.eval('document.getElementById("undo").click(), T.wait()');
				assert.equal(await p.eval(`T.control('${listed}').closest('.listed').querySelector('.listnote').hidden`), true);
			}
			// a route: one step to add, one to take out
			if (routes) {
				const count = () => p.eval('T.tab().querySelectorAll(".vroute:not([hidden])").length');
				const was = await count();
				await p.eval('T.tab().querySelector(".vroutes .add").click(), T.wait()');
				assert.equal(await count(), was + 1);
				await p.eval('[...T.tab().querySelectorAll(".vroute:not([hidden]) .out")].at(-1).click(), T.wait()');
				assert.equal(await count(), was);
				for (let i = 0; i < 2; i++) await p.eval('document.getElementById("undo").click(), T.wait()');
				assert.equal(await count(), was);
			}
			// a drag is one step, and undo takes it back
			const before = await p.eval('T.voice()'), steps = await p.eval('editor.state.history().length');
			const slides = await p.eval(`${JSON.stringify(paths)}.find(x => !T.control(x).matches('.choice, .expand, select'))`);
			const middle = await p.eval(`+T.control('${slides}').getAttribute('aria-valuenow') > (+T.control('${slides}').getAttribute('aria-valuemax')) / 2`);
			await p.drag(`T.control('${slides}')`, middle ? -40 : 40);
			assert.notEqual(await p.eval('T.voice()'), before, `${slides} dragged`);
			assert.equal(await p.eval('editor.state.history().length'), steps + 1);
			await p.eval('document.getElementById("undo").click(), T.wait()');
			assert.equal(await p.eval('T.voice()'), before);
			// back over the choice of synth itself, and again
			for (let i = 0; i < voices.length - 1; i++) await p.eval('document.getElementById("undo").click(), T.wait()');
			await p.eval('document.getElementById("undo").click(), T.wait()');
			assert.deepEqual([await p.eval('T.synth().value'), await p.eval('T.voice()'), await p.eval('!!T.control("ops.0.level")')], ['dexed', dx7, true]);
			await p.eval('document.getElementById("redo").click(), T.wait()');
			assert.deepEqual([await p.eval('T.synth().value'), await p.eval(`!!T.control('${paths[0]}')`)], [name, true]);
			// kept over a reload; and the DX7 has the voice that it had
			await p.eval(`T.pick(T.tab().querySelectorAll('.patch select')[1], '${voices.length - 1}')`);
			await p.load(url);
			await p.eval(Tools);
			assert.deepEqual([await p.eval('T.synth().value'), await p.eval('T.name()')], [name, voices.at(-1).name]);
			await p.eval(`T.pick(T.synth(), 'dexed')`);
			assert.deepEqual([await p.eval('T.name()'), await p.eval('T.voice()')], [first, dx7]);
		}
		assert.deepEqual([p.errors, p.dialogs], [[], []]);

		// files dropped on the page: a performance, a voice, a WAV for a synth that takes one; what it does not know is said
		const drop = (files, at = 'document.body') => p.eval(`(async () => {
			const d = new DataTransfer();
			for (const [name, data] of ${JSON.stringify(files)}) d.items.add(new File([typeof data === 'string' ? data : new Uint8Array(data)], name));
			for (const type of ['dragover', 'drop']) (${at}).dispatchEvent(new DragEvent(type, { dataTransfer: d, bubbles: true, cancelable: true }));
			await new Promise(r => setTimeout(r, 200));
		})()`);
		const steps = await p.eval('editor.state.history().length'), rom = await p.eval(`(() => {
			const C = editor.cores.first, D = C.voices; return [...D.toSysex(D.fromTable({ ...C.initVoice(), name: 'DROPPED' }).bytes, 1)]; })()`);
		await drop([['one.syx', rom]]);
		assert.equal((await p.eval('T.name()')).trim(), 'DROPPED');
		await drop([['two.syx', rom]], 'document.querySelectorAll(".tablabel")[1]');
		assert.equal(await p.eval('editor.state.get("tg.1.voice_data.name").trim()'), 'DROPPED');
		await p.eval(`T.pick(T.synth(), 'sampler')`);
		await drop([['My Clap.wav', 'RIFF']]);
		assert.equal(await p.eval('editor.state.get("tg.0.voice_data.font.file")'), 'samples/My Clap.wav');
		await drop([['three.syx', rom], ['a.txt', 'x'], ['b.lua', 'x']]);
		assert.ok(p.dialogs.length === 2 && /TG 1 plays the synth sampler/.test(p.dialogs[0]) && /a\.txt: not a file/.test(p.dialogs[1]) && /b\.lua/.test(p.dialogs[1]));
		p.dialogs.length = 0;
		while (await p.eval('editor.state.history().length') > steps) await p.eval('document.getElementById("undo").click(), T.wait()');
		// the card's own performances: each can be picked, is shown as picked, and is not kept as the person's
		const own = await p.eval('[...document.querySelectorAll("#perf optgroup option")].map(o => o.value)');
		assert.ok(own.length >= 9);
		const mine = await p.eval('document.querySelectorAll("#perf > option").length');
		for (const v of own) {
			await p.eval(`T.pick(document.getElementById('perf'), '${v}')`);
			assert.equal(await p.eval('document.getElementById("perf").value'), v);
		}
		assert.ok(await p.eval('document.querySelectorAll("#perf > option").length') <= mine + 1);
		for (const v of own) await p.eval('document.getElementById("undo").click(), T.wait()');

		// an export has what is heard: with Compare, the voice as it was, and it is said
		assert.deepEqual(await p.eval(`(async () => {
			const made = URL.createObjectURL, files = [], out = [], { state, compared } = editor;
			URL.createObjectURL = blob => { files.push(blob); return made.call(URL, blob); };
			const press = (text, at = T.tab()) => [...at.querySelectorAll('.tgbar button')].find(b => b.textContent === text).click();
			const said = () => /Exported as you hear it/.test(document.body.textContent);
			press('Mark');
			const was = state.get('tg.0.voice_data.name');
			state.set('tg.0.voice_data.name', 'EDITED');
			const all = async () => {
				press('Export TG…'); document.getElementById('perfexport').click(); press('Export voice…');
				const [tg, perf, syx] = await Promise.all(files.splice(0).map(f => f.text()));
				return [tg, perf, syx].map(t => [t.includes('EDITED'), t.includes(was.trim())]);
			};
			out.push((await all()).map(x => x[0]), said());
			press('Compare');
			for (let i = 0; i < 200 && !compared.has(0); i++) await new Promise(r => setTimeout(r, 50));
			out.push((await all()).map(x => x[0]), said(), state.get('tg.0.voice_data.name'));
			press('Compare');
			state.undo();
			URL.createObjectURL = made;
			return out;
		})()`), [[true, true, true], false, [false, false, false], true, 'EDITED']);
		// (asked at each voice: this TG is detuned, which a DX7 file has not)
		assert.ok(p.dialogs.length === 2 && p.dialogs.splice(0).every(d => /leaves out/.test(d)));
		assert.deepEqual([p.errors, p.dialogs], [[], []]);

		// on a phone: the dropdown in sight, and the parts that there are
		const small = await b.page(url, { width: 393, height: 852, mobile: true });
		await small.eval(Tools);
		await small.eval(`T.pick(T.synth(), 'dexed')`);	// (the browser may have kept the last page's edit a moment before its last change)
		for (const name of cores) {
			await small.eval('document.querySelector("#parts [data-part=op3]").click()');
			await small.eval(`T.pick(T.synth(), '${name}')`);
			// (each part shows something, and all of the voice is in one)
			const shown = await small.eval(`(async () => { const out = {}; for (const b of [...document.querySelectorAll('#parts button')]) { b.click(); await T.wait();
				out[b.dataset.part] = [...T.tab().querySelectorAll('.group')].filter(g => g.offsetHeight).length; } document.querySelector('#parts button').click(); return out; })()`);
			assert.equal(Object.keys(shown).at(-1), 'tg');
			assert.ok(Object.values(shown).every(n => n > 0) && !Object.keys(shown).some(p => /^op/.test(p)), JSON.stringify(shown));
			assert.equal(Object.values(shown).reduce((a, b) => a + b), await small.eval('T.tab().querySelectorAll(".group").length'));
			const [bottom, height, voice] = await small.eval('[T.synth().getBoundingClientRect().bottom, innerHeight, T.tab().querySelector(".area-voice").offsetHeight]');
			assert.ok(bottom > 0 && bottom < height / 2 && voice > 0, `the dropdown and the voice in sight: ${[bottom, height, voice]}`);
			assert.ok(await small.eval('document.documentElement.scrollWidth <= innerWidth'), 'nothing sticks out at the side');
			await small.eval(`T.pick(T.synth(), 'dexed')`);
			assert.equal(await small.eval('[...document.querySelectorAll("#parts button:not([hidden])")].length'), 8);
		}
		assert.deepEqual(small.errors, []);
	} finally {
		await b.close();
		server.close();
	}
});

test('the page: a DX7 bank put together, kept over a reload, and on a phone', { skip, timeout: 60000 }, async () => {
	const server = await serve([]), b = await startBrowser(path);
	try {
		const p = await b.page(server.url);
		const line = (list, i) => `document.querySelectorAll('#${list} li')[${i}]`, by = id => `document.getElementById('${id}')`;
		const place = i => p.eval(`${line('bankplaces', i)}.textContent`), wait = 'new Promise(r => setTimeout(r, 30))';
		const choose = (id, value) => p.eval(`(() => { const e = ${by(id)}; e.value = ${JSON.stringify(value)}; e.dispatchEvent(new Event(e.tagName === 'SELECT' ? 'change' : 'input')); return ${wait}; })()`);
		await p.eval('new Promise(r => { editor.state.set("tg.0.cutoff", 50); setTimeout(r, 0); })');
		const edit = await p.eval('JSON.stringify(editor.state.root)');
		await p.click(by('bankmake'));
		assert.deepEqual([await p.eval(`${by('bankdialog')}.open`), await place(0), await p.eval(`${by('banksave')}.disabled`)], [true, ' 1  INIT VOICE', true]);
		// two of the TGs', by the button, each in the next place; then a bank's, found by its name, on a place chosen
		await p.click(by('bankput'));
		await p.click(by('bankput'));
		const tg = await p.eval('editor.state.get("tg.0.voice_data.name")');
		assert.deepEqual([await place(0), await place(1), await place(2)], [` 1  ${tg}`, ` 2  ${tg}`, ' 3  INIT VOICE']);
		await choose('banksource', 'bank0');
		await choose('bankfind', 'marimba');
		assert.equal(await p.eval(`document.querySelectorAll('#bankvoices li').length`), 1);
		await p.click(line('bankplaces', 31));
		await p.click(line('bankvoices', 0));
		await p.click(by('bankput'));
		assert.match(await place(31), /^32 {2}MARIMBA/);
		// all of a list, from the place chosen; and back
		await choose('bankfind', 'strings');
		await p.click(line('bankplaces', 9));
		await p.click(by('bankall'));
		assert.deepEqual([await place(9), await place(11)].map(t => t.slice(0, 11)), ['10  STRINGS', '12  STRINGS']);
		await p.click(by('bankundo'));
		assert.equal(await place(9), '10  INIT VOICE');
		// a name typed, left by a click on another place: both are done
		await p.click(line('bankplaces', 1));
		await p.eval(`${by('bankrename')}.select()`);
		await p.ask('Input.insertText', { text: 'Second' });
		await p.click(line('bankplaces', 0));
		assert.deepEqual([await place(1), await p.eval(`${by('bankrename')}.value`)], [' 2  Second', tg.trimEnd()]);
		await p.click(by('bankdown'));
		assert.deepEqual([await place(0), await place(1)], [' 1  Second', ` 2  ${tg}`]);
		await p.click(by('bankclear'));
		assert.equal(await place(1), ' 2  INIT VOICE');
		// undo is the bank's; the edit behind it stays as it was
		const undo = () => p.eval(`(() => { const e = ${by('bankplaces')}; e.focus(); e.dispatchEvent(new KeyboardEvent('keydown', { key: 'z', ctrlKey: true, bubbles: true, cancelable: true })); return ${wait}; })()`);
		await undo();
		assert.equal(await place(1), ` 2  ${tg}`);
		// (and redo, by either of its keys)
		const key = (key, shiftKey) => p.eval(`(() => { ${by('bankplaces')}.dispatchEvent(new KeyboardEvent('keydown', { key: '${key}', ctrlKey: true, shiftKey: ${shiftKey}, bubbles: true, cancelable: true })); return ${wait}; })()`);
		for (const [k, shift] of [['Z', true], ['y', false]]) {
			await key(k, shift);
			assert.equal(await place(1), ' 2  INIT VOICE');
			await undo();
			assert.equal(await place(1), ` 2  ${tg}`);
		}
		assert.equal(await p.eval('JSON.stringify(editor.state.root)'), edit);
		// saved: what is lost is said, by the place
		await p.click(by('banksave'));
		assert.equal(p.dialogs.length, 1);
		assert.match(p.dialogs[0], /\n {2}Place 1 \(Second\): .*\n {2}Place 2 \([^)]+\): the TG's filter \(classic, cutoff 50, /);
		assert.ok(!p.dialogs[0].includes('Place 32'));
		await p.load(server.url);
		await p.click(by('bankmake'));
		assert.deepEqual([await place(0), await place(31).then(t => t.slice(0, 11))], [' 1  Second', '32  MARIMBA']);
		assert.deepEqual(p.errors, []);

		const small = await b.page(server.url, { width: 393, height: 852, mobile: true });
		await small.eval(`document.documentElement.dataset.layout = 'phone'`);
		await small.click(by('phonemenu'));
		await small.click(by('bankmake'));
		const box = await small.eval(`(() => { const b = ${by('bankdialog')}.getBoundingClientRect(), e = ${by('banksave')}.getBoundingClientRect(); return [b.left >= 0, b.right <= innerWidth, b.top >= 0, e.bottom <= innerHeight, ${by('bankdialog')}.scrollWidth <= ${by('bankdialog')}.clientWidth]; })()`);
		assert.deepEqual(box, [true, true, true, true, true]);
		assert.deepEqual(small.errors, []);
	} finally {
		await b.close();
		server.close();
	}
});

test('the page: two fingers, a paste over other synths\' voices, Compare after an undo, a menu by its keys, a folder dropped', { skip, timeout: 60000 }, async () => {
	const server = await serve([]), b = await startBrowser(path);
	try {
		// a second finger on a slider, and on an envelope's handle: one step, which ends
		const small = await b.page(server.url, { width: 393, height: 852, mobile: true });
		await small.ask('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
		const touch = (type, ...points) => small.ask('Input.dispatchTouchEvent', { type, touchPoints: points.map(([x, y, id]) => ({ x, y, id })) });
		await small.click('document.querySelector("#parts [data-part=tg]")');
		const steps = await small.eval('editor.state.history().length');
		const [x, y] = await small.place('document.querySelector(\'[data-path="tg.0.volume"]\')');
		await touch('touchStart', [x, y, 1]);
		for (let i = 1; i < 6; i++) await touch('touchMove', [x - 6 * i, y, 1]);
		await touch('touchStart', [x - 30, y, 1], [x + 40, y, 2]);
		await touch('touchMove', [x - 40, y, 1], [x + 60, y, 2]);
		await touch('touchEnd', [x - 40, y, 1]);
		await touch('touchEnd');
		await new Promise(r => setTimeout(r, 100));
		assert.deepEqual(await small.eval('[editor.state.open(), editor.state.history().length]'), [false, steps + 1]);
		assert.deepEqual(small.errors, []);

		const p = await b.page(server.url);
		await p.eval(Tools);
		// a paste over a TG keeps the voices it had on other synths, and the one it played
		const [one, two] = cores.filter(c => c !== 'piano');
		const press = text => p.eval(`[...T.tab().querySelectorAll('.tgbar button')].find(b => b.textContent === '${text}').click(), T.wait()`);
		await p.eval('Object.defineProperty(navigator, "clipboard", { value: { readText: async () => { throw new Error(); }, writeText: async () => {} } }), 0');
		await press('Copy');
		await p.eval(`T.pick(T.synth(), '${one}')`);
		await p.eval('editor.state.set("tg.0.voice_data.name", "MYHOUR")');
		await p.eval(`T.pick(T.synth(), '${two}')`);
		await p.eval('editor.state.set("tg.0.voice_data.name", "MYOTHER")');
		await press('Paste');
		assert.equal(await p.eval('T.synth().value'), 'dexed');
		for (const [name, voice] of [[one, 'MYHOUR'], [two, 'MYOTHER']]) {
			await p.eval(`T.pick(T.synth(), '${name}')`);
			assert.equal(await p.eval('editor.state.get("tg.0.voice_data.name")'), voice);
		}

		// Compare after another voice was picked and undone: the voice before it, as it came
		await p.eval(`T.pick(T.tab().querySelectorAll('.patch select')[1], '1')`);
		const came = await p.eval('editor.state.get("tg.0.voice_data.name")');
		await p.eval('editor.state.set("tg.0.voice_data.name", "EDITED")');
		await p.eval(`T.pick(T.tab().querySelectorAll('.patch select')[1], '2')`);
		await p.eval('document.getElementById("undo").click(), T.wait()');
		await press('Compare');
		assert.equal(await p.eval(`(async () => { for (let i = 0; i < 200 && !editor.compared.has(0); i++) await new Promise(r => setTimeout(r, 50));
			return editor.compared.get(0)?.voice_data.name; })()`), came);
		await press('Compare');

		// a choice's menu: its letters are no notes, and its Esc closes it alone
		await p.eval(`T.pick(T.synth(), 'dexed')`);
		assert.equal(await p.eval(`(() => {
			const heard = [], hear = e => heard.push(e.key), menu = () => document.querySelector('ul.menu');
			document.addEventListener('keydown', hear);
			const key = (at, key) => at.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
			const choice = T.control('lfo.wave');
			choice.focus();
			key(choice, 'Enter');
			heard.length = 0;
			if (!menu()) return 'no menu';
			for (const k of ['ArrowDown', 's', 'Escape']) key(menu(), k);
			document.removeEventListener('keydown', hear);
			return heard.join() + (menu() ? ' open' : '');
		})()`), '');

		// a folder among files dropped: the others are taken, and it is said
		const taken = await p.eval(`(async () => {
			const folder = new File(['x'], 'folder');
			folder.arrayBuffer = () => Promise.reject(new DOMException('', 'NotFoundError'));
			const { readFiles } = await import('./js/drop.js');
			const { got, unread } = await readFiles([folder, new File(['ab'], 'b.syx')]);
			return [got.map(f => f.name + f.bytes.length), unread];
		})()`);
		assert.deepEqual(taken, [['b.syx2'], ['folder']]);
		assert.deepEqual(p.errors, []);
	} finally {
		await b.close();
		server.close();
	}
});

test('the live page: another voice chosen on the Pi ends what can be undone; with no Pi it takes no change', { skip, timeout: 60000 }, async () => {
	const server = await serve([]), b = await startBrowser(path);
	try {
		const { sysex } = JSON.parse(readFileSync(new URL('schema.json', site), 'utf8'));
		const before = readFileSync(new URL('pistandin.js', import.meta.url), 'utf8').replace('SYSEX', () => JSON.stringify(sysex));
		const p = await b.page(server.url.replace('index', 'live'), { before, ready: `'live' in window` });
		const until = text => p.eval(`(async () => { for (let i = 0; i < 300 && !(${text}); i++) await new Promise(r => setTimeout(r, 50)); return !!(${text}); })()`);
		await p.eval(`document.getElementById('connect').click(), 0`);
		assert.ok(await until(`window.live?.state.get('tg1.voice.feedback') === 3`));
		await p.eval(`live.state.set('tg1.voice.feedback', 7), 0`);
		assert.ok(await until(`PI.v['tg1.voice.feedback'] === 7`));
		assert.equal(await p.eval('live.state.canUndo()'), true);
		await p.eval(`PI.tell({ 'tg1.voice': 2, 'tg1.voice_name': 'V2', 'tg1.voice.feedback': 1 }), 0`);
		assert.ok(await until(`live.state.get('tg1.voice_name') === 'V2'`));
		assert.equal(await p.eval('live.state.canUndo()'), false);
		await p.eval(`PI.silent = true, document.getElementById('connect').click(), 0`);
		assert.deepEqual(await p.eval(`[document.getElementById('page').inert, document.getElementById('volume').inert]`), [true, true]);
		await p.eval('PI.silent = false, 0');
		assert.deepEqual(p.errors, []);
	} finally {
		await b.close();
		server.close();
	}
});
