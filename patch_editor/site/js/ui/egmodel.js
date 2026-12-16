// The DX7 envelopes as the engine runs them: Synth_Dexed's env.cpp (an
// operator's, with ACCURATE_ENVELOPE, as it is built) and pitchenv.cpp
// (the pitch EG's), step for step, to draw. Each runs once per block of
// 64 samples at 44.1 kHz (at other rates the steps are scaled to keep the
// times), so a segment's time is its blocks.
//
//   segments(kind, rates, levels) -> four segments, 1 to 4:
//     { from, to, seconds, points: [[seconds, y], ...] }
//   kind: Amp (y: 0 silent to 1 the peak, in the engine's log level, as
//   the levels 0 to 99 are) or Pitch (y: -1 to 1, about four octaves).
//   Segment 4 starts at the key's release, from segment 3's level.
//
//   level(kind, y) -> the level 0..99 nearest y
//   rateFor(kind, rate, from, level, seconds) -> the rate 0..99 whose
//     segment, from y `from` to `level`, takes nearest to seconds
//     (nearest as the graph counts it: in log time)

const Block = 64 / 44100;		// seconds a step takes

// env.cpp
const levellut = [0, 5, 9, 13, 17, 20, 23, 25, 27, 29, 31, 33, 35, 37, 39, 41, 42, 43, 45, 46];
const statics = [
	1764000, 1764000, 1411200, 1411200, 1190700, 1014300, 992250,
	882000, 705600, 705600, 584325, 507150, 502740, 441000, 418950,
	352800, 308700, 286650, 253575, 220500, 220500, 176400, 145530,
	145530, 125685, 110250, 110250, 88200, 88200, 74970, 61740,
	61740, 55125, 48510, 44100, 37485, 31311, 30870, 27562, 27562,
	22050, 18522, 17640, 15435, 14112, 13230, 11025, 9261, 9261, 7717,
	6615, 6615, 5512, 5512, 4410, 3969, 3969, 3439, 2866, 2690, 2249,
	1984, 1896, 1808, 1411, 1367, 1234, 1146, 926, 837, 837, 705,
	573, 573, 529, 441, 441,
];
const scaleoutlevel = l => l >= 20 ? 28 + l : levellut[l];
const Outlevel = scaleoutlevel(99) << 5;	// an operator at output level 99
const ampTarget = l => Math.max(16, ((scaleoutlevel(l) >> 1) << 6) + Outlevel - 4256);
const AmpTop = ampTarget(99);			// (in level_ >> 16)

// pitchenv.cpp
const pitchenvRate = [
	1, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12,
	12, 13, 13, 14, 14, 15, 16, 16, 17, 18, 18, 19, 20, 21, 22, 23, 24,
	25, 26, 27, 28, 30, 31, 33, 34, 36, 37, 38, 39, 41, 42, 44, 46, 47,
	49, 51, 53, 54, 56, 58, 60, 62, 64, 66, 68, 70, 72, 74, 76, 79, 82,
	85, 88, 91, 94, 98, 102, 106, 110, 115, 120, 125, 130, 135, 141, 147,
	153, 159, 165, 171, 178, 185, 193, 202, 211, 232, 243, 254, 255,
];
const pitchenvTab = [
	-128, -116, -104, -95, -85, -76, -68, -61, -56, -52, -49, -46, -43,
	-41, -39, -37, -35, -33, -32, -31, -30, -29, -28, -27, -26, -25, -24,
	-23, -22, -21, -20, -19, -18, -17, -16, -15, -14, -13, -12, -11, -10,
	-9, -8, -7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10,
	11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27,
	28, 29, 30, 31, 32, 33, 34, 35, 38, 40, 43, 46, 49, 53, 58, 65, 73,
	82, 92, 103, 115, 127,
];
const PitchUnit = Math.floor(64 * (1 << 24) / (21.3 * 44100) + 0.5);

const Points = 40;			// most points a curved segment is drawn with

// One amp segment from level_ `start` (Q16) to level index l at rate r:
// [blocks, end level_, points as [block, level_]]
function ampSegment(start, r, l, first) {
	const target = ampTarget(l) * 65536;
	const qrate = Math.min(63, (r * 41) >> 6);
	const inc = (4 + (qrate & 3)) * 2 ** (2 + 6 + (qrate >> 2));
	if (target === start || (first && l === 0)) {
		// held where it is, for a time (ACCURATE_ENVELOPE)
		let count = r < 77 ? statics[r] : 20 * (99 - r);
		if (r < 77 && first && l === 0) count = Math.floor(count / 20);
		const blocks = Math.max(1, Math.ceil(count / 64));
		return [blocks, start, [[0, start], [blocks, start]]];
	}
	if (target < start) {
		const blocks = Math.ceil((start - target) / inc);
		return [blocks, target, [[0, start], [blocks, target]]];
	}
	const all = [[0, start]];
	let level = start, n = 0;
	for (;;) {
		n++;
		if (level < 1716 * 65536) level = 1716 * 65536;
		level += Math.floor(((17 << 24) - level) / 2 ** 24) * inc;
		if (level >= target) { all.push([n, target]); break; }
		all.push([n, level]);
	}
	const every = Math.ceil(all.length / Points);
	const points = all.filter((p, i) => i % every === 0 || i === all.length - 1);
	return [n, target, points];
}

function pitchSegment(start, r, l) {
	const target = pitchenvTab[l] * 2 ** 19;
	const inc = pitchenvRate[r] * PitchUnit;
	const blocks = Math.max(1, Math.ceil(Math.abs(target - start) / inc));
	return [blocks, target, [[0, start], [blocks, target]]];
}

export const Amp = {
	name: 'amp',
	y: level_ => Math.min(1, level_ / 65536 / AmpTop),
	levelY: l => ampTarget(l) / AmpTop,
	start: () => 0,
	segment: (start, r, l, i) => ampSegment(start, r, l, i === 0),
	signed: false,
};
export const Pitch = {
	name: 'pitch',
	y: level_ => level_ / 2 ** 19 / 128,
	levelY: l => pitchenvTab[l] / 128,
	start: levels => pitchenvTab[levels[3]] * 2 ** 19,
	segment: (start, r, l) => pitchSegment(start, r, l),
	signed: true,
	semitones: y => y * 128 * 12 / 32,		// level_ is log2 in Q24
};

export function segments(kind, rates, levels) {
	const out = [];
	let level = kind.start(levels);
	for (let i = 0; i < 4; i++) {
		const [blocks, end, points] = kind.segment(level, rates[i], levels[i], i);
		out.push({
			from: kind.y(level), to: kind.y(end), seconds: blocks * Block,
			points: points.map(([n, v]) => [n * Block, kind.y(v)]),
		});
		level = end;
	}
	return out;
}

// the level whose y is nearest
export function level(kind, y) {
	let best = 0;
	for (let l = 1; l < 100; l++)
		if (Math.abs(kind.levelY(l) - y) < Math.abs(kind.levelY(best) - y)) best = l;
	return best;
}

// a segment's time from y `from` to level l at rate r
function seconds(kind, from, r, l, i) {
	const start = kind === Amp ? from * AmpTop * 65536 : from * 128 * 2 ** 19;
	return kind.segment(Math.round(start), r, l, i)[0] * Block;
}

// the rate (0..99) whose time is nearest to want, in log time
// (a higher rate is never slower: the first rate at or under want, or the
// one before it)
export function rateFor(kind, i, from, l, want) {
	let lo = 0, hi = 99;
	while (lo < hi) {
		const mid = (lo + hi) >> 1;
		if (seconds(kind, from, mid, l, i) <= want) hi = mid;
		else lo = mid + 1;
	}
	if (lo === 0) return 0;
	const a = Math.log(seconds(kind, from, lo - 1, l, i) / want);
	const b = Math.log(want / seconds(kind, from, lo, l, i));
	return a < b ? lo - 1 : lo;
}

// a time, short: "4 ms", "0.35 s", "12 s"
export function time(s) {
	if (s < 0.1) return `${Math.max(1, Math.round(s * 1000))} ms`;
	if (s < 10) return `${s.toFixed(s < 1 ? 2 : 1)} s`;
	return `${Math.round(s)} s`;
}
