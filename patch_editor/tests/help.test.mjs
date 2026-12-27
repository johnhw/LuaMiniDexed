// The Help tab (site/help.html) is docs/patch_editor.md as tools/md2html.py
// makes it (run that after changing the doc), and index.html and live.html
// preload every module they import (add a new module's link there).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('help.html is up to date with docs/patch_editor.md', () => {
	const tool = fileURLToPath(new URL('../../tools/md2html.py', import.meta.url));
	const r = spawnSync('python3', [tool, '--check'], { encoding: 'utf8' });
	assert.equal(r.status, 0, r.stderr || r.error?.message);
});

test('the pages preload every module they import', async () => {
	const { readFileSync, readdirSync } = await import('node:fs');
	const site = new URL('../site/', import.meta.url);
	const text = file => readFileSync(new URL(file, site), 'utf8');
	const reached = new Set();
	const reach = file => {
		if (reached.has(file)) return;
		reached.add(file);
		if (file === 'engine.mjs') return;
		for (const [, from] of text(file).matchAll(/^(?:import|export) .*?from '(\.[^']+)';/gms))
			reach(new URL(from, new URL(file, 'http://x/')).pathname.slice(1));
	};
	for (const page of ['index.html', 'live.html']) {
		const html = text(page);
		const listed = [...html.matchAll(/<link rel="modulepreload" href="([^"]+)">/g)].map(m => m[1]);
		const before = new Set(reached);
		reached.clear();
		reach(/<script type="module" src="([^"]+)">/.exec(html)[1]);
		assert.deepEqual(listed.sort(), [...reached].sort(), page);
		for (const f of before) reached.add(f);
	}
	// none is left over (the worklet's are its own)
	const all = ['', 'core/', 'core/dexed/', 'ui/'].flatMap(d => readdirSync(new URL(`js/${d}`, site)).filter(f => f.endsWith('.js')).map(f => `js/${d}${f}`));
	assert.deepEqual(all.filter(f => !reached.has(f)).sort(), ['js/timeline.js', 'js/worklet.js']);
});
