// player.js: the MIDI file player. A file (midi.js's readMidiFile) plays
// from the start, once or round and round; its messages are handed to the
// engine a little ahead of their time (lookahead), each stamped with it,
// and the worklet runs each at its time (audio.js's at, timeline.js), so
// the page's timers need not be on time.
//
//   const p = createPlayer({ send, at, cancel, release, now, onChange,
//                            timers, lookahead, every })
//     send(data)       plays a message (midi.js's play, routed)
//     at(time, fn)     the calls fn makes, at time (audio.js's at)
//     cancel()         what waits for its time dropped (audio.js's cancel)
//     release()        the file's notes let go, its controllers at rest
//                      (sound.js's release('file:'))
//     now()            the time now, in seconds (the AudioContext's)
//     onChange()       after a load, a play or a stop
//     timers           { set(fn, ms), clear(id) }: setInterval's
//     lookahead        seconds handed over ahead (0.25); every: ms between
//                      looks (25)
//   p.load(file)       a file to play ({ events, duration, name }); stops
//   p.play(), p.stop()
//   p.loop             true: round and round (the end is the tracks' end)
//   p.playing, p.file
//   p.position()       seconds into the file

export function createPlayer({ send, at, cancel, release, now, onChange = () => {},
	timers = { set: (fn, ms) => setInterval(fn, ms), clear: id => clearInterval(id) },
	lookahead = 0.25, every = 25 }) {
	let file = null, playing = false, timer = null, start = 0, next = 0;
	const p = {
		loop: false,
		get playing() { return playing; },
		get file() { return file; },
		load(f) {
			p.stop();
			file = f;
			onChange();
		},
		play() {
			if (!file || playing) return;
			playing = true;
			start = now() + 0.05;
			next = 0;
			timer = timers.set(look, every);
			look();
			onChange();
		},
		stop() {
			if (!playing) return;
			playing = false;
			timers.clear(timer);
			cancel();
			release();
			onChange();
		},
		position() {
			if (!playing || !file) return 0;
			let pos = now() - start;
			if (pos < 0 && start > 0) pos += file.duration;	// (the next round handed over)
			return Math.max(0, Math.min(pos, file.duration));
		},
	};
	function look() {
		if (!playing) return;
		const horizon = now() + lookahead;
		const ev = file.events;
		for (;;) {
			if (next < ev.length) {
				const e = ev[next];
				if (start + e.time > horizon) return;
				at(start + e.time, () => send(e.data));
				next++;
				continue;
			}
			const end = start + file.duration;
			if (p.loop && file.duration > 0 && ev.length > 0) {
				if (end > horizon) return;
				at(end, release);		// (a note the file leaves held)
				start = end;
				next = 0;
				continue;
			}
			if (now() >= end) p.stop();
			return;
		}
	}
	return p;
}
