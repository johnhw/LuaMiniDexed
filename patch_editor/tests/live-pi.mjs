// The live page's side (js/remote.js) with a real MiniDexed: Web MIDI faked over
// the UDP that tests/usbmididev.py (or tests/hw/midibridge.py) hands to it. What it has,
// each parameter made into a control, a TG watched, a value set and heard of, a voice picked.
// Not one of run.sh's: tests/run-remote.sh runs it.
//
//   node patch_editor/tests/live-pi.mjs PORT LISTEN

import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import { readFileSync } from 'node:fs';
import { piProtocol } from '../site/js/topi.js';
import { freeRoute, matrixNames, routeTargets } from '../site/js/matrix.js';
import { connectSynth, parameters, sliderSpec } from '../site/js/remote.js';

const [port, listen] = process.argv.slice(2).map(Number);
const udp = dgram.createSocket('udp4');
await new Promise(r => udp.bind(listen, '127.0.0.1', r));
const listeners = new Set();
let got = null;
udp.on('message', data => {
	for (const b of data) {
		if (b === 0xF0) got = [];
		if (!got) continue;
		got.push(b);
		if (b === 0xF7) {
			for (const fn of listeners) fn({ data: Uint8Array.from(got) });
			got = null;
		}
	}
});
const Pi = piProtocol(JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')).sysex);
const sender = Pi.createSender({ request: async () => ({
	outputs: new Map([[1, { name: 'Pi', send: m => udp.send(Uint8Array.from(m), port, '127.0.0.1') }]]),
	inputs: new Map([[1, { addEventListener: (_, fn) => listeners.add(fn), removeEventListener: (_, fn) => listeners.delete(fn) }]]),
}) });
await sender.open();

const begun = Date.now();
const synth = await connectSynth(Pi, sender, 'Pi');
const d = synth.description;
console.log(`live: ${d.core.label}, ${d.groups.length} groups, ${Date.now() - begun} ms`);
const rows = parameters(d, 1).filter(g => g.of !== 'moved').flatMap(g => g.rows);	// (moved: only a route's)
for (const r of rows) {
	if (['lfo', 'eg', 'route'].includes(r.kind)) continue;	// (a table: matrix.js's)
	const spec = sliderSpec(r, d.lists);
	// (a card may have no file of a list, and a synth one bank)
	assert.ok(spec ? spec.choices ? spec.choices.length > (r.list ? 0 : 1) : (spec.min < spec.max || r.path === 'bank') && spec.step > 0 : r.kind === 'string', r.name);
}
const wait = async (done, what, ms = 20000) => {
	const end = Date.now() + ms;
	while (!done()) {
		assert.ok(Date.now() < end, what);
		await new Promise(r => setTimeout(r, 5));
	}
};
const values = {}, texts = {};
await synth.watch(['tg1.', 'reverb.'], a => { Object.assign(values, a.values); Object.assign(texts, a.texts); });
const mine = rows.filter(r => /^(tg1|reverb)\./.test(r.name)).map(r => r.name);
const from = Date.now();
await wait(() => mine.every(name => name in values), 'every value watched');
console.log(`live: ${mine.length} values, ${Date.now() - from} ms`);
const pan = (await synth.set(['tg1.pan', values['tg1.pan'] === 30 ? 40 : 30])).values['tg1.pan'];
assert.ok(pan === 30 || pan === 40);
const { voices } = await synth.bank(values['tg1.bank']);
const voice = values['tg1.voice'] === 2 ? 3 : 2;
delete values['tg1.voice_name'];
await synth.set(['tg1.voice', voice]);
await wait(() => values['tg1.voice_name'] === voices[voice - 1], 'the voice picked, by name');
// the matrix: every number of it told, a route put in and taken out, a wrong one said
const targets = routeTargets(d), mod = {};
await synth.watch(matrixNames(d), a => Object.assign(mod, a.values));
const state = { get: name => mod[name] };
await wait(() => rows.filter(r => /^(mod\.|macro)/.test(r.name)).every(r => r.name in mod), 'the matrix watched');
const at = freeRoute(state, 64);
assert.ok(at > 0 && targets.has('pitch_bend') && targets.has('macro1') && !targets.has('mono'));
const route = { source: 'macro1', by: 'lfo1', target: 'pan', tg: [1, 2], depth: 0 };
assert.deepEqual((await synth.set([`mod.route${at}`, route])).values[`mod.route${at}`], route);
assert.match((await synth.set([`mod.route${at}`, { ...route, target: 'none' }])).errors[`mod.route${at}`], /none/);
assert.equal((await synth.set([`mod.route${at}`, false])).values[`mod.route${at}`], false);
const reply = Date.now();
for (let i = 0; i < 20; i++) await synth.set(['tg1.volume', 80 + i]);
console.log(`live: a set and its answer, ${(Date.now() - reply) / 20} ms`);
await synth.set(['tg1.volume', 100]);
// the page made again, the old one just gone (its watch lasts 10 s yet): every value is told again. (A gone
// page asks no more: one that renewed would take the link's watch back every 4 s, and a synth with many values,
// the SID's, was never told the rest)
await synth.close();
const gone = await connectSynth(Pi, sender, 'Pi', { renew: 60000 });
await gone.watch(['tg1.', 'reverb.'], () => {});
const reloaded = await connectSynth(Pi, sender, 'Pi'), told = {};
await reloaded.watch(['tg1.', 'reverb.'], a => Object.assign(told, a.values));
await wait(() => mine.every(name => name in told), 'every value, after a reload', 9000);	// (before the old watch ends; the two share the link: the DX7's 289 take 5 s in QEMU)
await reloaded.close();
udp.close();
console.log('live: PASS');
process.exit(0);	// (the gone page's renewal, a minute away, would hold node till then)
