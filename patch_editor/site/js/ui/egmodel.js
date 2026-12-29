// The DX7 envelopes as the engine runs them, to draw: an operator's
// (Synth_Dexed's env.cpp, at output level 99) and the pitch EG's
// (pitchenv.cpp), run by the engine itself (ed_eg_segments), a step a
// block of 64 samples at its rate, so the drawing is the sound's. And
// those of another synth that has them (src/audio/dx7notes.h).
//
//   useEngine(engine)   the engine (the page's own instance, started) to
//                       run them; first. ready(): there is one (the live
//                       page has none)
//   segments(kind, rates, levels) -> four segments, 1 to 4:
//     { from, to, seconds, points: [[seconds, y], ...] }
//   kind: Amp (y: 0 silent to 1 the peak, in the engine's log level, as
//   the levels 0 to 99 are), Line (y: 0 to 1, a straight line: what a
//   route has of an envelope) or Pitch (y: -1 to 1, half the range either way:
//   Pitch.semitones(y, range in octaves)).
//   Segment 4 starts at the key's release, from segment 3's level.
//
//   scaling(values) -> each key's level against 99's, dB (an operator's
//   scaling by the key): the output level, the breakpoint, the left and
//   the right depth and curve (0 to 3)
//
//   time(seconds) -> it, short: "4 ms", "0.35 s"

const Points = 40;			// most points a segment is drawn with
const Stride = 2 + 2 * Points;		// (floats a segment: seconds, count, points)

let M = null, buf = 0;
export function useEngine(engine) {
	M = engine;
	buf = M._malloc(8 + 4 * 4 * Stride);
}
export const ready = () => M !== null;

export const Amp = { name: 'amp', id: 0, signed: false };
export const Line = { name: 'line', id: 2, signed: false };
export const Pitch = {
	name: 'pitch', id: 1, signed: true,
	semitones: (y, range) => y * range / 2 * 12,
};

export function segments(kind, rates, levels) {
	M.HEAPU8.set([...rates, ...levels].map(v => Math.max(0, Math.min(99, Math.round(v) || 0))), buf);
	if (!M._ed_eg_segments(kind.id, buf, buf + 4, Points, buf + 8)) throw new Error('the engine did not run the envelope');
	const f = M.HEAPF32.subarray((buf + 8) >> 2, ((buf + 8) >> 2) + 4 * Stride);
	return Array.from({ length: 4 }, (_, i) => {
		const s = f.subarray(i * Stride, (i + 1) * Stride);
		const points = Array.from({ length: s[1] }, (_, k) => [s[2 + 2 * k], s[3 + 2 * k]]);
		return { from: points[0][1], to: points.at(-1)[1], seconds: s[0], points };
	});
}

export function scaling(values) {
	M.HEAPU8.set(values, buf);
	M._ed_key_scaling(buf, buf + 8);
	return Array.from(M.HEAPF32.subarray((buf + 8) >> 2, ((buf + 8) >> 2) + 128));
}

// a time, short: "4 ms", "0.35 s", "12 s"
export function time(s) {
	if (s < 0.1) return `${Math.max(1, Math.round(s * 1000))} ms`;
	if (s < 10) return `${s.toFixed(s < 1 ? 2 : 1)} s`;
	return `${Math.round(s)} s`;
}
