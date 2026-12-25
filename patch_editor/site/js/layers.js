// layers.js: soft layers: lua/layers.lua (which says what they are) and what synth.lua
// makes of a TG's settings with it, in JavaScript. Checked against the Pi's
// (tests/vectors/dx7.json, fades).
//
//   range(v, low, high, width, curve, first, last)   the gain of a note or velocity v, 0 to 1
//   gains(low, high, width, curve, first)   of 0 to 127, or null: width 0, or all are 1

export const Least = 0.001;		// (a note at less is not played)
export const Curves = {
	equal_power: x => Math.sin(x * Math.PI / 2),
	linear: x => x,
	's-curve': x => x * x * (3 - 2 * x),
	exponential: x => 10 ** (-48 * (1 - x) / 20),
};

const fade = (x, curve) => (!(x > 0) ? 0 : x >= 1 ? 1 : (Curves[curve] ?? Curves.equal_power)(x));

export function range(v, low, high, width, curve, first = 0, last = 127) {
	if (width <= 0) return v >= low && v <= high ? 1 : 0;
	let gain = 1;
	if (low > first) gain = fade((v - low + 0.5) / width + 0.5, curve);
	if (high < last) gain *= fade((high + 0.5 - v) / width + 0.5, curve);
	return gain;
}

export function gains(low, high, width, curve, first = 0) {
	if (width <= 0) return null;
	const t = Array.from({ length: 128 }, (_, v) => {
		const g = range(v, low, high, width, curve, first);
		return g < Least ? 0 : g;
	});
	return t.every(g => g === 1) ? null : t;
}
