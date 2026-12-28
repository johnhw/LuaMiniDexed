// The editor as one file a page (tools/editor-single.py), to open from a disk: its loader run here on a made-up
// page, and what it makes checked (each module's text as it changed it parses, and each import is a file of the
// page: the import map's, or the worklet's own data: URLs); and, if this computer has a headless Chromium
// (browser.mjs), the page opened from its file, with no error anywhere.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawn, spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import vm from 'node:vm';
import { findBrowser, startBrowser } from './browser.mjs';

const tool = new URL('../../tools/editor-single.py', import.meta.url).pathname;
const site = new URL('../site/', import.meta.url).pathname;
const out = mkdtempSync(`${tmpdir()}/editor-single-`);
const made = spawnSync('python3', [tool, site, out], { encoding: 'utf8' });
process.on('exit', () => rmSync(out, { recursive: true, force: true }));
const Pages = ['minidexed-editor.html', 'minidexed-live.html'];

const parses = text => new Promise(resolve => {
	const p = spawn(process.execPath, ['--input-type=module', '--check', '-'], { stdio: ['pipe', 'ignore', 'pipe'] });
	let err = '';
	p.stderr.on('data', d => { err += d; });
	p.on('close', code => resolve(code === 0 ? null : err.split('\n').slice(0, 4).join('\n')));
	p.stdin.end(text);
});
const specifiers = text => [...text.matchAll(/\b(?:from|import)\s*(['"])([^'"]+)\1/g)].map(m => m[2]);

// The page's loader, run with a made-up page at file:///page/: what it made
async function load(page) {
	const html = readFileSync(`${out}/${page}`, 'utf8');
	const files = html.match(/<script type="application\/json" id="mdx-files">(.*?)<\/script>/s)[1];
	const loader = html.match(/<script>(\n\(\(\) => \{.*?\}\)\(\);\n)<\/script>/s)[1];
	const blobs = [];
	let map = null;
	class FakeURL extends URL { static createObjectURL(b) { blobs.push(b); return `blob:test/${blobs.length - 1}`; } }
	class AudioWorklet { addModule(url) { return url; } }
	const document = {
		getElementById: () => ({ textContent: files }),
		createElement: () => ({}),
		currentScript: { after: el => { map = JSON.parse(el.textContent).imports; } },
	};
	const context = { document, location: { href: 'file:///page/' + page }, URL: FakeURL, Blob, Response, Request,
		TextDecoder, TextEncoder, atob, btoa, fetch: () => assert.fail('fetched from the network'), AudioWorklet, JSON, Promise };
	context.window = context;
	context.globalThis = context;
	vm.runInNewContext(loader, context);
	const modules = {};
	for (const [url, blob] of Object.entries(map)) modules[url] = await blobs[+blob.split('/')[1]].text();
	return { map, modules, context, files: JSON.parse(files) };
}

test('the one-file pages: what the loader makes of each module parses, and each import is there', async () => {
	assert.equal(made.status, 0, made.stderr);
	for (const page of Pages) {
		const { map, modules, context, files } = await load(page);
		const js = Object.keys(files).filter(p => /\.m?js$/.test(p));
		assert.equal(Object.keys(map).length, js.length, `${page}: a module of the site's is not in the import map`);
		const wrong = [];
		for (const [url, text] of Object.entries(modules)) {
			for (const s of specifiers(text)) if (s.startsWith('file:') && !(s in map)) wrong.push(`${url}: ${s}`);
			assert.doesNotMatch(text, /import\.meta\.url/, `${url}: import.meta.url left as it was`);
		}
		assert.deepEqual(wrong, [], `${page}: imports of no file`);
		const bad = (await Promise.all(Object.entries(modules).map(async ([url, text]) => [url, await parses(text)]))).filter(([, e]) => e);
		assert.deepEqual(bad, [], `${page}: modules that no longer parse`);
		// (the worklet: data: URLs all the way down)
		const top = await new context.AudioWorklet().addModule('file:///page/js/worklet.js');
		const seen = new Set();
		const walk = async url => {
			if (seen.has(url)) return;
			seen.add(url);
			assert.match(url, /^data:text\/javascript/, `the worklet imports ${url.slice(0, 80)}`);
			const text = decodeURIComponent(url.slice(url.indexOf(',') + 1));
			assert.equal(await parses(text), null, `a worklet module does not parse: ${text.slice(0, 80)}`);
			for (const s of specifiers(text)) await walk(s);
		};
		await walk(top);
		assert.ok(seen.size >= 3, `the worklet's modules: ${seen.size}`);
		// (fetch: a file of the site, from the page; nothing from the network)
		const r = await context.window.fetch('schema.json');
		assert.ok((await r.json()).cores, 'schema.json, fetched');
	}
});

const path = findBrowser();
test('the one-file pages in a browser, opened from their files', { skip: !path && 'no Chromium on this computer ($CHROME says where one is), or a Node before 22', timeout: 60000 }, async () => {
	const b = await startBrowser(path);
	try {
		const p = await b.page(`file://${out}/minidexed-editor.html`);
		assert.deepEqual(p.errors, [], 'the editor: errors');
		assert.equal(await p.eval('document.querySelectorAll(".tabwrap").length > 0'), true, 'the editor: its tabs');
	} finally {
		await b.close();
	}
});
