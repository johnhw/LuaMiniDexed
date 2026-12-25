// The Help tab (site/help.html) is docs/patch_editor.md as tools/md2html.py
// makes it (run that after changing the doc), and index.html preloads
// every module the page imports (add a new module's link there).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('help.html is up to date with docs/patch_editor.md', () => {
	const tool = fileURLToPath(new URL('../../tools/md2html.py', import.meta.url));
	const r = spawnSync('python3', [tool, '--check'], { encoding: 'utf8' });
	assert.equal(r.status, 0, r.stderr || r.error?.message);
});

test('index.html preloads every module the page imports', async () => {
	const { readFileSync, readdirSync } = await import('node:fs');
	const site = new URL('../site/', import.meta.url);
	const html = readFileSync(new URL('index.html', site), 'utf8');
	const listed = new Set([...html.matchAll(/<link rel="modulepreload" href="([^"]+)">/g)].map(m => m[1]));
	const modules = ['engine.mjs',
		...readdirSync(new URL('js/', site)).filter(f => f.endsWith('.js')).map(f => `js/${f}`),
		...readdirSync(new URL('js/core/', site)).filter(f => f.endsWith('.js')).map(f => `js/core/${f}`),
		...readdirSync(new URL('js/ui/', site)).filter(f => f.endsWith('.js')).map(f => `js/ui/${f}`)]
		.filter(f => f !== 'js/worklet.js' && f !== 'js/timeline.js');		// (the worklet's, not the page's)
	assert.deepEqual([...listed].sort(), modules.sort());
});
