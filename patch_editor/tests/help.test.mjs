// The Help tab (site/help.html) is docs/patch_editor.md as tools/md2html.py
// makes it: run that after changing the doc.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

test('help.html is up to date with docs/patch_editor.md', () => {
	const tool = fileURLToPath(new URL('../../tools/md2html.py', import.meta.url));
	const r = spawnSync('python3', [tool, '--check'], { encoding: 'utf8' });
	assert.equal(r.status, 0, r.stderr || r.error?.message);
});
