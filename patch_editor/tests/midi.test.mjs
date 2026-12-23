// MIDI in and the MIDI file player: midi.js (the messages as the Pi plays
// them; MIDI files read), sound.js's sources (each channel's own notes and
// controllers), timeline.js (the worklet's timed calls), player.js (the
// lookahead, the loop, stopping) and midiin.js (Web MIDI, faked).
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import createEngine from '../site/engine.mjs';
import { completeSchema } from '../site/js/schema.js';
import { dx7 } from '../site/js/dx7.js';
import { perfFiles } from '../site/js/perffile.js';
import { createSound } from '../site/js/sound.js';
import { play, readMidiFile } from '../site/js/midi.js';
import { createTimeline } from '../site/js/timeline.js';
import { createPlayer } from '../site/js/player.js';
import { createMidiIn } from '../site/js/midiin.js';

// ---- a Standard MIDI File, written here

const vlq = n => {
	const out = [n & 0x7F];
	while ((n >>= 7)) out.unshift((n & 0x7F) | 0x80);
	return out;
};
const u32 = n => [(n >>> 24) & 255, (n >>> 16) & 255, (n >>> 8) & 255, n & 255];
const chunk = (tag, body) => [...tag].map(c => c.charCodeAt(0)).concat(u32(body.length), body);
// a track: [[delta, ...bytes]], with an end of track
const track = events => chunk('MTrk', [...events.flatMap(([d, ...b]) => [...vlq(d), ...b]), 0, 0xFF, 0x2F, 0]);
const smf = (format, division, tracks) =>
	new Uint8Array([...chunk('MThd', [0, format, 0, tracks.length, division >> 8, division & 255]), ...tracks.flat()]);

test('a type 0 file: times, running status, SysEx and meta events skipped', () => {
	const f = readMidiFile(smf(0, 96, [track([
		[0, 0xFF, 0x03, 4, ...Buffer.from('Tune')],
		[0, 0x90, 60, 100],
		[0, 64, 90],			// (running status: note 64)
		[0, 0xF0, 2, 0x7E, 0xF7],	// (SysEx: skipped)
		[96, 0x80, 60, 0],
		[0, 0x80, 64, 0],
		[48, 0xB0, 64, 127],
		[48, 0xE0, 0, 0x40],
	])]));
	assert.equal(f.format, 0);
	assert.equal(f.name, 'Tune');
	assert.deepEqual(f.events.map(e => [e.time, ...e.data]), [
		[0, 0x90, 60, 100], [0, 0x90, 64, 90], [0.5, 0x80, 60, 0], [0.5, 0x80, 64, 0],
		[0.75, 0xB0, 64, 127], [1, 0xE0, 0, 0x40]]);
	assert.equal(f.duration, 1);
});

test('a type 1 file: tracks merged in time, the tempo map from any track, the end at the tracks\' end', () => {
	const f = readMidiFile(smf(1, 480, [
		track([[0, 0xFF, 0x51, 3, 0x07, 0xA1, 0x20], [960, 0xFF, 0x51, 3, 0x03, 0xD0, 0x90]]),	// 120, then 240 bpm at beat 2
		track([[0, 0x91, 60, 100], [960, 0x81, 60, 0], [960, 0xC1, 5]]),
		track([[480, 0x92, 67, 80], [1920, 0x82, 67, 0]]),
	]));
	assert.equal(f.tracks, 3);
	assert.deepEqual(f.events.map(e => [e.time, e.data[0]]),
		[[0, 0x91], [0.5, 0x92], [1, 0x81], [1.5, 0xC1], [1.75, 0x82]], '0.5 s a beat, then 0.25 from tick 960');
	// a track that ends later makes the loop longer
	const g = readMidiFile(smf(1, 480, [track([[0, 0x90, 60, 100], [480, 0x80, 60, 0]]), chunk('MTrk', [...vlq(1920), 0xFF, 0x2F, 0])]));
	assert.equal(g.duration, 2);
});

test('SMPTE time, and files that are not right', () => {
	const f = readMidiFile(smf(0, (0xE7 << 8) | 40, [track([[0, 0x90, 60, 1], [1000, 0x80, 60, 0]])]));	// 25 fps, 40 a frame
	assert.equal(f.events[1].time, 1);
	assert.throws(() => readMidiFile(new Uint8Array([1, 2, 3])), /not a MIDI file/);
	assert.throws(() => readMidiFile(smf(2, 96, [track([])])), /type 2/);
	const whole = smf(0, 96, [track([[0, 0x90, 60, 100], [96, 0x80, 60, 0]])]);
	assert.throws(() => readMidiFile(whole.subarray(0, whole.length - 6)), /cut short/);
	assert.throws(() => readMidiFile(smf(0, 96, [chunk('MTrk', [0, 60, 100])])), /no status/);
});

// ---- the messages, as midi.lua plays them

test('the messages: notes, the performance controls, the channel modes; the rest left out', () => {
	const log = [];
	const fake = new Proxy({}, { get: (o, name) => (...args) => log.push([name, ...args]) });
	const to = ch => ({ channel: ch, source: `midi:${ch}` });
	const each = msgs => msgs.map(m => { log.length = 0; const what = play(fake, m, to); return [what, ...log.map(l => JSON.stringify(l))]; });
	const t3 = { channel: 3, source: 'midi:3' };
	assert.deepEqual(each([[0x92, 60, 100], [0x92, 60, 0], [0x82, 60, 64]]), [
		['note', JSON.stringify(['noteOn', t3, 60, 100])],
		['note', JSON.stringify(['noteOff', t3, 60])],
		['note', JSON.stringify(['noteOff', t3, 60])]]);
	const sent = msgs => each(msgs).map(([, l]) => l && JSON.parse(l).slice(2));
	assert.deepEqual(sent([[0xB2, 1, 64], [0xB2, 2, 5], [0xB2, 4, 6], [0xB2, 11, 100], [0xB2, 64, 63], [0xB2, 64, 64],
		[0xB2, 66, 127], [0xB2, 69, 0], [0xD2, 90], [0xE2, 0, 0], [0xE2, 0x7F, 0x7F], [0xE2, 0, 0x40]]), [
		['mod_wheel', 64], ['breath_control', 5], ['foot_control', 6], ['expression', 100], ['sustain', false], ['sustain', true],
		['sostenuto', true], ['hold', false], ['aftertouch', 90], ['pitch_bend', -8192], ['pitch_bend', 8191], ['pitch_bend', 0]]);
	assert.deepEqual(each([[0xB2, 123, 0], [0xB2, 120, 0], [0xB2, 121, 0], [0xFF]]).map(([w, l]) => [w, JSON.parse(l)[0], JSON.parse(l)[2]]),
		[['control', 'notesOff', false], ['control', 'notesOff', true], ['control', 'resetControllers', undefined], ['reset', 'panic', undefined]]);
	// what would change the edit, not play it; and what the Pi leaves to scripts
	assert.deepEqual(each([[0xC2, 5], [0xB2, 0, 1], [0xB2, 7, 100], [0xB2, 10, 0], [0xB2, 74, 10], [0xB2, 125, 0],
		[0xA2, 60, 50], [0xF0, 0x7E, 0xF7], [0xF8]]).map(([w, ...l]) => [w, l.length]), Array(9).fill([null, 0]));
});

// ---- the sound's sources

const M = await createEngine();
M._ed_init(48000, 8, 16, 0);
const schema = completeSchema(JSON.parse(readFileSync(new URL('../site/schema.json', import.meta.url), 'utf8')), M);
const scratch = M._malloc(16);
const D = dx7(schema, { tx81zFreq: ext => { M.HEAPU8.set(ext, scratch); return M._ed_tx81z_freq(scratch); } });
const F = perfFiles(schema, D, { tgs: 8 });
const demo = () => F.read(readFileSync(new URL('../site/demo/performance.json', import.meta.url), 'utf8'), 'performance').value;
const controlId = name => { for (let i = 0; ; i++) if (M.UTF8ToString(M._ed_control_name(i)) === name) return i; };
const paramId = name => { for (let id = 0; ; id++) if (M.UTF8ToString(M._ed_tg_param_name(id)) === name) return id; };

function rig() {
	const log = [];
	const sound = createSound({ schema, DX7: D, engine: M, call: (...c) => log.push(c), tgs: 8 });
	const edit = demo();
	for (const tg of edit.tg) tg.channel = 'off';
	Object.assign(edit.tg[0], { channel: 1 });
	Object.assign(edit.tg[1], { channel: 2 });
	Object.assign(edit.tg[2], { channel: 'omni' });
	sound.sync(edit);
	log.length = 0;
	return { sound, log, of: name => log.filter(c => c[0] === name).map(c => c.slice(1)) };
}

test('each channel its own notes: the same key held on two channels, let go one at a time', () => {
	const r = rig();
	const ch = n => ({ channel: n, source: `midi:${n}` });
	r.sound.noteOn(ch(1), 60, 100);
	r.sound.noteOn(ch(2), 60, 100);
	assert.deepEqual(r.of('ed_keydown'), [[0, 60, 100], [2, 60, 100], [1, 60, 100], [2, 60, 100]], 'no key up between');
	assert.deepEqual(r.of('ed_keyup'), []);
	r.log.length = 0;
	r.sound.noteOff(ch(2), 60);
	assert.deepEqual(r.of('ed_keyup'), [[1, 60], [2, 60]]);
	r.log.length = 0;
	r.sound.noteOff({}, 60);
	assert.deepEqual(r.of('ed_keyup'), [], 'the PC keyboard\'s are its own');
	// All Notes Off on channel 1; All Sound Off cuts them too
	r.sound.noteOn(ch(1), 62, 100);
	r.log.length = 0;
	r.sound.notesOff(ch(1));
	assert.deepEqual(r.of('ed_keyup'), [[0, 60], [2, 60], [0, 62], [2, 62]]);
	r.log.length = 0;
	r.sound.notesOff(ch(1), true);
	assert.deepEqual(r.of('ed_control'), [[0, controlId('notes_off'), 0], [2, controlId('notes_off'), 0]]);
});

test('the controllers: each its engine call; a channel\'s back at rest only where it put them', () => {
	const r = rig();
	const ch = n => ({ channel: n, source: `midi:${n}` });
	const refresh = controlId('refresh');
	r.sound.control(ch(1), 'aftertouch', 90);
	r.sound.control(ch(1), 'sostenuto', 1);
	r.sound.control(ch(1), 'expression', 100);
	assert.deepEqual(r.log, [
		['ed_control', 0, controlId('aftertouch'), 90], ['ed_control', 0, refresh, 0],
		['ed_control', 2, controlId('aftertouch'), 90], ['ed_control', 2, refresh, 0],
		['ed_control', 0, controlId('sostenuto'), 1], ['ed_control', 2, controlId('sostenuto'), 1],
		['ed_tg_param', 0, paramId('expression'), 100], ['ed_tg_param', 2, paramId('expression'), 100]]);
	r.sound.control(ch(2), 'sustain', 1);
	r.sound.control(ch(1), 'sustain', 1);
	r.log.length = 0;
	r.sound.control(ch(2), 'sustain', 0);
	assert.deepEqual(r.of('ed_control').map(c => c[0]), [1, 2], 'channel 2\'s TGs (the omni TG too, as on the Pi), not channel 1\'s');
	r.log.length = 0;
	r.sound.resetControllers(ch(1));
	assert.ok(r.of('ed_control').every(c => c[0] === 0 || c[0] === 2));
	assert.deepEqual(r.of('ed_tg_param'), [[0, paramId('expression'), 127], [2, paramId('expression'), 127]]);
	// a source's TGs, wherever they are now: a file stopped
	r.sound.control({ channel: 2, source: 'file:2' }, 'mod_wheel', 80);
	r.sound.noteOn({ channel: 2, source: 'file:2' }, 64, 100);
	r.log.length = 0;
	r.sound.release('file:');
	assert.deepEqual(r.of('ed_keyup'), [[1, 64], [2, 64]]);
	assert.deepEqual(r.of('ed_control'), [[1, controlId('mod_wheel'), 0], [1, refresh, 0], [2, controlId('mod_wheel'), 0], [2, refresh, 0]]);
	r.log.length = 0;
	r.sound.release('file:');
	assert.deepEqual(r.log, [], 'once');
});

// ---- the worklet's timeline

test('the timeline: in time order, at the quantum; cancel keeps the note offs', () => {
	const ran = [];
	const q = createTimeline(calls => ran.push(...calls.map(c => c[0] + c[1])));
	q.add(0.3, [['ed_keydown', 'c']]);
	q.add(0.1, [['ed_keydown', 'a']]);
	q.add(0.3, [['ed_keyup', 'd']]);
	q.add(0.2, [['ed_keydown', 'b'], ['ed_keyup', 'b']]);
	q.due(0.1);
	assert.deepEqual(ran, []);
	q.due(0.2001);
	assert.deepEqual(ran, ['ed_keydowna', 'ed_keydownb', 'ed_keyupb']);
	ran.length = 0;
	q.cancel();
	assert.deepEqual(ran, ['ed_keyupd'], 'the note on dropped, the note off run');
	assert.equal(q.length, 0);
});

// ---- the player

function playerRig(file) {
	let t = 0, timer = null;
	const handed = [], log = [];
	const p = createPlayer({
		send: data => log.push(['send', ...data]),
		at: (time, fn) => { handed.push(time); fn(); },
		cancel: () => log.push(['cancel']),
		release: () => log.push(['release']),
		now: () => t,
		timers: { set: fn => (timer = fn), clear: () => (timer = null) },
		lookahead: 0.25,
	});
	p.load(file);
	return { p, handed, log, advance: s => { t += s; timer?.(); }, get timer() { return timer; } };
}
const twoNotes = { duration: 1, events: [
	{ time: 0, data: [0x90, 60, 100] }, { time: 0.5, data: [0x80, 60, 0] }, { time: 0.6, data: [0x90, 62, 100] }, { time: 0.9, data: [0x80, 62, 0] }] };

test('the player hands each message over ahead of its time, stamped with it', () => {
	const r = playerRig(twoNotes);
	r.p.play();
	assert.deepEqual(r.handed, [0.05], 'only what falls within the lookahead');
	r.advance(0.3);
	assert.deepEqual(r.handed, [0.05, 0.55]);
	r.advance(0.5);
	assert.deepEqual(r.handed.map(x => +x.toFixed(9)), [0.05, 0.55, 0.65, 0.95]);
	assert.ok(r.p.playing);
	assert.ok(Math.abs(r.p.position() - 0.75) < 1e-9);
	r.advance(0.3);
	assert.ok(!r.p.playing, 'stopped at the end');
	assert.deepEqual(r.log.slice(-2), [['cancel'], ['release']]);
	assert.equal(r.timer, null);
});

test('the loop goes round, letting go at the end; stop drops what waits', () => {
	const r = playerRig(twoNotes);
	r.p.loop = true;
	r.p.play();
	r.advance(0.9);
	assert.deepEqual(r.handed.map(x => +x.toFixed(2)), [0.05, 0.55, 0.65, 0.95, 1.05, 1.05]);
	assert.deepEqual(r.log.slice(-2), [['release'], ['send', 0x90, 60, 100]], 'the end lets go, then round again');
	assert.ok(Math.abs(r.p.position() - 0.85) < 1e-9, 'the position: of the round playing');
	r.p.stop();
	assert.deepEqual(r.log.slice(-2), [['cancel'], ['release']]);
	assert.ok(!r.p.playing);
	r.advance(5);
	assert.equal(r.handed.length, 6, 'nothing after a stop');
});

// ---- MIDI in

test('MIDI in: every input, those plugged in later, off again; refused and missing', async () => {
	const inputs = new Map([['a', { name: 'Keys' }]]);
	const access = { inputs };
	const got = [];
	let lost = 0;
	const m = createMidiIn({ onMessage: (data, name) => got.push([name, ...data]), onLost: () => lost++, request: async () => access });
	assert.equal(m.state, 'off');
	await m.enable();
	assert.equal(m.state, 'on');
	assert.deepEqual(m.inputs, ['Keys']);
	inputs.get('a').onmidimessage({ data: [0x90, 60, 100] });
	inputs.set('b', { name: 'Pads' });
	access.onstatechange();
	assert.deepEqual(m.inputs, ['Keys', 'Pads']);
	inputs.get('b').onmidimessage({ data: [0x99, 36, 90] });
	assert.deepEqual(got, [['Keys', 0x90, 60, 100], ['Pads', 0x99, 36, 90]]);
	assert.equal(lost, 0);
	inputs.delete('b');			// (unplugged: what it held is let go)
	access.onstatechange();
	assert.deepEqual([m.inputs, lost], [['Keys'], 1]);
	m.disable();
	assert.equal(lost, 1);
	assert.equal(m.state, 'off');
	assert.equal(inputs.get('a').onmidimessage, null);

	const refused = createMidiIn({ onMessage() {}, request: async () => { throw new Error('denied'); } });
	await refused.enable();
	assert.deepEqual([refused.state, refused.error], ['denied', 'denied']);
	const none = createMidiIn({ onMessage() {}, request: null });
	none.request = undefined;
	assert.ok(['unsupported', 'off'].includes(none.state));
});
