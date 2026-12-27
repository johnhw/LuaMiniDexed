// code.js (the core sid): what the patch editor asks of a synth core that its description cannot say (src/cores/api.md, The
// patch editor's part).

// The chip's filter, as reSID's render has it here (patches/resid-render.diff): two integrators, solved together at
// twice the audio rate, and the switches' sum of high, band and low. Tests hold it to the sound.
const Rate = 96000, Points = 160, Lowest = 30, Highest = 18000;
export function response(cutoff, resonance, { low, band, high }, hz) {
	const w = Math.tan(Math.PI * hz / Rate) / Math.tan(Math.PI * Math.min(cutoff, 0.45 * Rate) / Rate);	// (1: at the cutoff)
	const k = 1 / (0.707 + resonance / 15);
	const below = [1 - w * w, k * w];				// s² + ks + 1, at s = iw
	const above = [(high ? w * w : 0) - (low ? 1 : 0), band ? w : 0];		// -(high s² + low) + band s
	return Math.hypot(...above) / Math.hypot(...below);
}

export const drawings = {
	filter: {
		reads: ['filter.cutoff', 'filter.resonance', 'filter.low', 'filter.band', 'filter.high', 'chip'],
		curve(get, native) {
			const hz = native('md_sid_cutoff', get('chip') === '8580' ? 1 : 0, get('filter.cutoff'));
			const ways = { low: get('filter.low'), band: get('filter.band'), high: get('filter.high') };
			const at = `${hz < 1000 ? `${Math.round(hz)} Hz` : `${(hz / 1000).toFixed(1)} kHz`} on a ${get('chip')}`;
			if (!ways.low && !ways.band && !ways.high) return { points: [], text: 'No way out of the filter: what goes in is not heard' };
			return { text: at, points: Array.from({ length: Points + 1 }, (_, i) => {
				const f = Lowest * (Highest / Lowest) ** (i / Points);
				return [f, 20 * Math.log10(Math.max(1e-5, response(hz, get('filter.resonance'), ways, f)))];
			}) };
		},
	},
};
