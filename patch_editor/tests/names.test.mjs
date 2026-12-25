// The names the tooltips show (site/js/names.js): the Pi's target names
// (src/lua/targets.lua) and OSC addresses (src/lua/osc.lua) for the
// editor's paths. Every voice and operator field of the schema must name
// a field voices.lua has (what targets.lua looks a voice parameter up in).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { luaName, oscAddress } from '../site/js/names.js';

const here = new URL('.', import.meta.url);
const schema = JSON.parse(readFileSync(new URL('../site/schema.json', here)));
const voicesLua = readFileSync(new URL('../../src/cores/dexed/lua/voices.lua', here), 'utf8');
// voices.lua's rows: { "name", offset, "Label", ... }
const fieldsOf = table => {
	const body = voicesLua.split(`M.${table} = {`)[1].split('\n}')[0];
	return new Set([...body.matchAll(/^\s*\{ "([\w.]+)",/gm)].map(m => m[1]));
};
const voiceFields = new Set([...fieldsOf('VoiceFields'), ...fieldsOf('VoiceExtFields')]);
const opFields = new Set([...fieldsOf('OpFields'), ...fieldsOf('ExtFields')]);

test('the examples', () => {
	assert.equal(luaName('tg.0.compressor.threshold'), 'tg1.compressor.threshold');
	assert.equal(luaName('tg.0.voice_data.algorithm'), 'tg1.voice.algorithm');
	assert.equal(luaName('tg.0.voice_data.pitch_eg.rates.0'), 'tg1.voice.pitch_eg.rate1');
	assert.equal(luaName('tg.2.voice_data.ops.1.levels.3'), 'tg3.op2.level4');
	assert.equal(luaName('tg.0.voice_data.ops.5.tx81z.coarse'), 'tg1.op6.tx81z.coarse');
	assert.equal(luaName('tg.0.voice_data.ops.0.amount', 2), 'tg1.op1.p2');
	assert.equal(luaName('effects.reverb.dattorro.predelay'), 'reverb.dattorro.predelay');
	assert.equal(luaName('tg.0.voice_data.name'), null);
	assert.equal(luaName('tempo'), null);
	assert.equal(oscAddress('tg3.op2.level4'), '/tg/3/op2/level4');
	assert.equal(oscAddress('reverb.size'), '/param/reverb/size');
});

test("every voice and operator field is voices.lua's", () => {
	for (const f of schema.voice) {
		if (f.path === 'name') continue;
		const n = luaName(`tg.0.voice_data.${f.path}`);
		assert.ok(voiceFields.has(n.replace(/^tg1\.voice\./, '')), `${f.path}: ${n}`);
	}
	for (const f of schema.op) {
		const n = luaName(`tg.0.voice_data.ops.0.${f.path}`);
		assert.ok(opFields.has(n.replace(/^tg1\.op1\./, '')), `${f.path}: ${n}`);
	}
	assert.ok(opFields.has('p1') && opFields.has('p2'));
});
