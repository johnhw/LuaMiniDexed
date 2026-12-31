// What a slider's typed text means: a number, or simple arithmetic, never
// eval. Text that starts with + * or / works on the current value: "+5",
// "*2", "/2". Anything else is the new value: "64", "-12", "64-12",
// "(1+2)*3". A number may end in k (thousands: "2.5k" is 2500), and the
// value's own unit may follow the whole ("375 ms", "2k Hz").
//
// parse(text, current, unit) is the number, or throws an Error saying
// what is wrong.

// How much more a number is as it is shown than as it is kept: 100 for a share of 1 that is shown in per cent ("55%" for 0.55), which
// is typed so too. text: as shown; most: the greatest as kept
export const shownBy = (text, most) => (/%$/.test(text ?? '') && most <= 10 ? 100 : 1);

export function parse(text, current = 0, unit = '') {
	let s = text.trim();
	if (unit && s.toLowerCase().endsWith(unit.toLowerCase()))
		s = s.slice(0, -unit.length).trim();
	if (s === '') throw new Error('empty');
	if (/^[+*/]/.test(s)) s = '(' + String(current) + ')' + s;

	let i = 0;
	const peek = () => { while (s[i] === ' ') i++; return s[i]; };
	const fail = what => { throw new Error(`${what} at "${s.slice(i) || 'the end'}"`); };

	function expr() {			// term (+|- term)*
		let v = term();
		for (let c = peek(); c === '+' || c === '-'; c = peek()) {
			i++;
			v = c === '+' ? v + term() : v - term();
		}
		return v;
	}
	function term() {			// unary (*|/ unary)*
		let v = unary();
		for (let c = peek(); c === '*' || c === '/'; c = peek()) {
			i++;
			const r = unary();
			if (c === '/' && r === 0) fail('division by 0');
			v = c === '*' ? v * r : v / r;
		}
		return v;
	}
	function unary() {
		const c = peek();
		if (c === '-') { i++; return -unary(); }
		if (c === '+') { i++; return unary(); }
		return primary();
	}
	function primary() {
		if (peek() === '(') {
			i++;
			const v = expr();
			if (peek() !== ')') fail('a ) expected');
			i++;
			return v;
		}
		const m = /^(\d+\.?\d*|\.\d+)(e[+-]?\d+)?/i.exec(s.slice(i));
		if (!m) fail('a number expected');
		i += m[0].length;
		let v = parseFloat(m[0]);
		const c = peek();
		if (c === 'k' || c === 'K') { i++; v *= 1000; }
		return v;
	}

	const v = expr();
	if (peek() !== undefined) fail('unexpected text');
	if (!Number.isFinite(v)) throw new Error('not a number');
	return v;
}
