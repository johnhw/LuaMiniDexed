// A headless Chromium for the tests: found, started, and driven over its DevTools protocol, with no packages.
//
//   findBrowser()             its path: $CHROME, one on PATH, or Playwright's newest; null: none, or a Node
//                             that cannot talk to it (before 22)
//   const b = await startBrowser(path)
//   const p = await b.page(url, { width, height, mobile, scale, before, ready })     once ready (JavaScript) is true in it:
//                             by default, once the page has made its window.editor. before: JavaScript run before the page's own
//     p.errors, p.dialogs     what the page threw or logged as an error or a warning; what it asked (each is agreed to)
//     p.on[METHOD] = fn       fn(params) at each event of DevTools' of that name ('Page.fileChooserOpened'); for
//                             Page.javascriptDialogOpening, in place of agreeing to it
//     await p.ask(METHOD, params)      a command of DevTools'
//     await p.eval(text)      JavaScript in the page: its value
//     await p.place(find)          the middle of find (JavaScript that gives an element), scrolled into sight: [x, y]
//     await p.drag(find, dx, dy)   a drag with the mouse, from there
//     await p.click(find)
//     await p.shot()          a picture, PNG bytes
//     await p.load(url), await p.close()
//   await b.downloads(folder, fn)   what a page saves goes to folder; fn(name) once it is there
//   await b.close()

import { spawn, spawnSync } from 'node:child_process';
import { existsSync, mkdtempSync, readdirSync, rmSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';

export function findBrowser() {
	if (typeof WebSocket !== 'function') return null;	// (Node 22 has it)
	if (process.env.CHROME) return process.env.CHROME;
	for (const name of ['chromium', 'chromium-browser', 'google-chrome', 'chrome']) {
		const r = spawnSync('which', [name], { encoding: 'utf8' });
		if (r.status === 0) return r.stdout.trim();
	}
	const cache = `${homedir()}/.cache/ms-playwright`;
	const all = existsSync(cache) ? readdirSync(cache).filter(d => /^chromium_headless_shell-\d+$/.test(d)).sort((a, b) => b.split('-')[1] - a.split('-')[1]) : [];
	return all.map(d => `${cache}/${d}/chrome-headless-shell-linux64/chrome-headless-shell`).find(existsSync) ?? null;
}

const sleep = ms => new Promise(r => setTimeout(r, ms));

export async function startBrowser(path) {
	const folder = mkdtempSync(`${tmpdir()}/editor-browser-`);
	const child = spawn(path, ['--headless', '--remote-debugging-port=0', `--user-data-dir=${folder}`, '--no-sandbox', '--disable-gpu', '--autoplay-policy=no-user-gesture-required',
		'--mute-audio', 'about:blank'],	// (muted: the page makes its sound all the same, and nobody hears each test's notes)
		{ stdio: ['ignore', 'ignore', 'pipe'] });
	const address = await new Promise((resolve, reject) => {
		let said = '';
		const late = setTimeout(() => { child.kill('SIGKILL'); reject(new Error('the browser did not start in 20 s')); }, 20000);
		child.on('exit', () => reject(new Error(`the browser ended: ${said}`)));
		child.stderr.on('data', d => { said += d; const m = /ws:\/\/\S+/.exec(said); if (m) { clearTimeout(late); resolve(m[0]); } });
	});
	const ws = new WebSocket(address), waiting = new Map(), listeners = new Set();
	let last = 0;
	await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = reject; });
	ws.onmessage = e => {
		const m = JSON.parse(e.data), w = waiting.get(m.id);
		if (!w) return listeners.forEach(fn => fn(m));
		waiting.delete(m.id);
		if (m.error) w.reject(new Error(m.error.message)); else w.resolve(m.result);
	};
	const send = (method, params, sessionId) => new Promise((resolve, reject) => {
		waiting.set(++last, { resolve, reject });
		ws.send(JSON.stringify({ id: last, method, params, sessionId }));
	});

	async function page(url, { width = 1440, height = 900, mobile = false, scale = 1, before = '', ready = '!!window.editor' } = {}) {
		const { targetId } = await send('Target.createTarget', { url: 'about:blank' });
		const { sessionId } = await send('Target.attachToTarget', { targetId, flatten: true });
		const ask = (method, params = {}) => send(method, params, sessionId);
		const p = { errors: [], dialogs: [], ask, on: {} };
		listeners.add(m => {
			if (m.sessionId !== sessionId) return;
			const { params } = m;
			if (m.method === 'Runtime.exceptionThrown') p.errors.push(params.exceptionDetails.exception?.description ?? params.exceptionDetails.text);
			if (m.method === 'Runtime.consoleAPICalled' && ['error', 'warning'].includes(params.type)) p.errors.push(params.args.map(a => a.value ?? a.description).join(' '));
			if (p.on[m.method]) p.on[m.method](params);
			else if (m.method === 'Page.javascriptDialogOpening') { p.dialogs.push(params.message); ask('Page.handleJavaScriptDialog', { accept: true }); }
		});
		p.eval = async expression => {
			const r = await ask('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
			if (r.exceptionDetails) throw new Error(r.exceptionDetails.exception?.description ?? r.exceptionDetails.text);
			return r.result.value;
		};
		p.load = async to => {
			await ask('Page.navigate', { url: to });
			for (let i = 0; i < 200; i++) {
				if (await p.eval(ready).catch(() => false)) return sleep(100);
				await sleep(50);
			}
			throw new Error(`the page did not start in 10 s: ${p.errors.join('; ')}`);
		};
		p.place = find => p.eval(`(() => { const e = ${find}; e.scrollIntoView({ block: 'center' }); const b = e.getBoundingClientRect(); return [b.x + b.width / 2, b.y + b.height / 2]; })()`);
		p.click = find => p.drag(find, 0);
		p.drag = async (find, dx, dy = 0) => {
			const [x, y] = await p.place(find);
			const mouse = (type, mx, my) => ask('Input.dispatchMouseEvent', { type, x: mx, y: my, button: type === 'mouseMoved' ? 'none' : 'left', buttons: type === 'mouseReleased' ? 0 : 1, clickCount: 1 });
			await ask('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
			await mouse('mousePressed', x, y);
			for (let i = 1; i <= 8 && (dx || dy); i++) await mouse('mouseMoved', x + dx * i / 8, y + dy * i / 8);
			await mouse('mouseReleased', x + dx, y + dy);
		};
		p.shot = async () => Buffer.from((await ask('Page.captureScreenshot', { format: 'png' })).data, 'base64');
		await ask('Runtime.enable');
		await ask('Page.enable');
		await ask('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: scale, mobile });
		p.close = () => send('Target.closeTarget', { targetId });
		if (before) await ask('Page.addScriptToEvaluateOnNewDocument', { source: before });
		await p.load(url);
		return p;
	}
	async function downloads(downloadPath, fn) {
		const names = new Map();
		listeners.add(({ method, params }) => {
			if (method === 'Browser.downloadWillBegin') names.set(params.guid, params.suggestedFilename);
			if (method === 'Browser.downloadProgress' && params.state === 'completed') fn(params.filePath?.split('/').at(-1) ?? names.get(params.guid));
		});
		await send('Browser.setDownloadBehavior', { behavior: 'allow', downloadPath, eventsEnabled: true });
	}
	async function close() {
		ws.close();
		const gone = new Promise(r => child.once('exit', r));
		child.removeAllListeners('exit');
		child.once('exit', () => {});
		child.kill('SIGKILL');
		await Promise.race([gone, sleep(2000)]);
		try { rmSync(folder, { recursive: true, force: true, maxRetries: 5 }); } catch { /* (still held: a temporary folder) */ }
	}
	return { page, downloads, close };
}
