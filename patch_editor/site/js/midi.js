// midi.js: MIDI messages, played as the Pi's midi.lua plays them, and MIDI
// files (Standard MIDI Files, types 0 and 1) read into timed messages.
//
//   play(sound, data, to)    one message (data: its bytes) on the sound
//                            (sound.js); to(channel) is where it goes ({
//                            channel, source }, as sound.js takes them).
//                            Returns what it was ('note', 'control', ...)
//                            or null: not played
//   readMidiFile(bytes)      { format, tracks, events: [{ time (s), data }],
//                            duration (s), name }; throws an Error saying
//                            what is wrong. duration runs to the
//                            tracks' ends (their end markers), for a loop
//
// What plays, as on the Pi: note on and off (velocity 0: off), the CCs of
// the performance controls (mod wheel 1, breath 2, foot 4, expression 11,
// sustain 64, sostenuto 66, hold 69: a switch on from 64), channel
// aftertouch, pitch bend, All Sound Off (120), Reset All Controllers (121),
// All Notes Off (123), and System Reset (every TG silent). Left out:
// what would change the edit rather than play it (program change, bank
// select, and the CCs mapped to a TG's settings, such as volume, pan and
// cutoff), poly aftertouch (on the Pi, only for a script), SysEx.

import { Switches } from './sound.js';

export const ControlCC = {
	1: 'mod_wheel', 2: 'breath_control', 4: 'foot_control', 11: 'expression',
	64: 'sustain', 66: 'sostenuto', 69: 'hold',
};

export function play(sound, data, to) {
	const status = data[0];
	if (status === 0xFF) { sound.panic(); return 'reset'; }
	if (status < 0x80 || status >= 0xF0) return null;
	const kind = status >> 4, d1 = data[1] & 0x7F, d2 = data[2] & 0x7F;
	const t = to((status & 15) + 1);
	switch (kind) {
	case 0x9:
		if (d2 > 0) { sound.noteOn(t, d1, d2); return 'note'; }
		sound.noteOff(t, d1);
		return 'note';
	case 0x8:
		sound.noteOff(t, d1);
		return 'note';
	case 0xB: {
		const name = ControlCC[d1];
		if (name) { sound.control(t, name, Switches.has(name) ? d2 >= 64 : d2); return 'control'; }
		if (d1 === 120 || d1 === 123) { sound.notesOff(t, d1 === 120); return 'control'; }
		if (d1 === 121) { sound.resetControllers(t); return 'control'; }
		return null;
	}
	case 0xD:
		sound.control(t, 'aftertouch', d1);
		return 'control';
	case 0xE:
		sound.control(t, 'pitch_bend', (d1 | (d2 << 7)) - 8192);
		return 'control';
	default:
		return null;
	}
}

// ---- MIDI files

const MaxEvents = 1 << 20;

export function readMidiFile(bytes) {
	const b = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
	let at = 0;
	const need = n => { if (at + n > b.length) throw new Error('cut short (damaged?)'); };
	const u8 = () => { need(1); return b[at++]; };
	const u16 = () => (u8() << 8) | u8();
	const u32 = () => ((u16() << 16) >>> 0) + u16();
	const tag = () => { need(4); return String.fromCharCode(...b.subarray(at, (at += 4))); };
	const vlq = () => {
		let v = 0;
		for (let i = 0; i < 4; i++) {
			const c = u8();
			v = v * 128 + (c & 0x7F);
			if (!(c & 0x80)) return v;
		}
		throw new Error('a bad length (damaged?)');
	};

	if (b.length < 14 || tag() !== 'MThd') throw new Error('not a MIDI file');
	const headerLength = u32();
	if (headerLength < 6) throw new Error('a bad header');
	const format = u16(), count = u16(), division = u16();
	at += headerLength - 6;
	if (format > 1) throw new Error(`a type ${format} MIDI file (types 0 and 1 are read)`);
	if (division === 0) throw new Error('a bad time division');

	// every event, with its tick, in each track's order
	const events = [], tempos = [];
	let name = null, tracks = 0, lastTick = 0;	// (the last event's, or a track's end)
	for (let n = 0; n < count && at + 8 <= b.length; ) {
		const kind = tag(), length = u32();
		const end = at + length;
		if (end > b.length) throw new Error('cut short (damaged?)');
		if (kind !== 'MTrk') { at = end; continue; }		// (an unknown chunk: skipped)
		n++;
		tracks++;
		let tick = 0, running = 0;
		while (at < end) {
			tick += vlq();
			if (tick > lastTick) lastTick = tick;
			let status = b[at];
			if (status & 0x80) at++;
			else if (running) status = running;
			else throw new Error('a data byte with no status (damaged?)');
			if (status === 0xFF) {
				const type = u8(), len = vlq();
				need(len);
				if (type === 0x51 && len === 3) tempos.push({ tick, us: (b[at] << 16) | (b[at + 1] << 8) | b[at + 2] });
				else if (type === 0x03 && name === null && tracks === 1 && len > 0)
					name = String.fromCharCode(...b.subarray(at, at + len)).trim() || null;
				at += len;
				if (type === 0x2F) break;
				running = 0;
			} else if (status === 0xF0 || status === 0xF7) {
				const len = vlq();
				need(len);
				at += len;
				running = 0;
			} else if (status >= 0xF0) {
				throw new Error(`a system message (0x${status.toString(16)}) in a track (damaged?)`);
			} else {
				const kind4 = status >> 4;
				const size = kind4 === 0xC || kind4 === 0xD ? 1 : 2;
				need(size);
				const data = [status, ...b.subarray(at, at + size)];
				at += size;
				running = status;
				if (events.length >= MaxEvents) throw new Error('too many events');
				events.push({ tick, data });
			}
		}
		at = end;
	}
	if (tracks === 0) throw new Error('no tracks');

	// ticks to seconds: the tempo map (any track's), or SMPTE time
	let seconds;
	if (division & 0x8000) {
		const fps = 256 - (division >> 8), perFrame = division & 0xFF;
		if (perFrame === 0) throw new Error('a bad time division');
		const s = 1 / ((fps === 29 ? 29.97 : fps) * perFrame);
		seconds = tick => tick * s;
	} else {
		const map = [{ tick: 0, us: 500000 }, ...tempos.sort((x, y) => x.tick - y.tick)];
		const marks = [];		// [tick, seconds at it, us a beat from it]
		let t = 0, prev = map[0];
		for (const m of map) {
			t += (m.tick - prev.tick) * prev.us / 1e6 / division;
			marks.push([m.tick, t, m.us]);
			prev = m;
		}
		seconds = tick => {
			let i = marks.length - 1;
			while (i > 0 && marks[i][0] > tick) i--;
			return marks[i][1] + (tick - marks[i][0]) * marks[i][2] / 1e6 / division;
		};
	}
	// in time order; at the same time, in each track's order (stable)
	const order = events.map((e, i) => i).sort((x, y) => events[x].tick - events[y].tick || x - y);
	const out = order.map(i => ({ time: seconds(events[i].tick), data: events[i].data }));
	return { format, tracks, events: out, duration: seconds(lastTick), name };
}
