// The algorithm: its diagram, drawn from the engine's own table (FmCore's,
// read with ed_algorithm_flags), above the algorithm's slider.
//
//   graph(flags) -> { carriers, links: [[from, to]], feedback: [from, to] }
//     flags: an algorithm's six operators' flags, OP6 first, as the engine
//     has them; operators are numbered 1..6
//   place(g) -> { [op]: { x, y } } (y 0: the carriers' row; x a column)
//   algorithmWidget(engine, slider, state, root) -> element: the diagram,
//     then the slider; it follows root.algorithm, root.feedback and each
//     operator's on (root.ops.N.on)

const InOne = 1 << 4, InTwo = 1 << 5, OutOne = 1 << 0, OutTwo = 1 << 1, Add = 1 << 2;
const FbIn = 1 << 6, FbOut = 1 << 7;

// The engine works the operators out OP6 first. Each reads a bus (the sum
// of the operators last written to it), and writes a bus (adding to it, or
// in place of what it held) or the output: a carrier.
export function graph(flags) {
	const buses = { 1: [], 2: [] };
	const carriers = [], links = [];
	let fbIn = 0, fbOut = 0;
	flags.forEach((f, o) => {
		const op = 6 - o;
		const from = f & InOne ? 1 : f & InTwo ? 2 : 0;
		if (from) for (const m of buses[from]) links.push([m, op]);
		const to = f & OutOne ? 1 : f & OutTwo ? 2 : 0;
		if (to) buses[to] = f & Add ? [...buses[to], op] : [op];
		else carriers.push(op);
		if (f & FbIn) fbIn = op;
		if (f & FbOut) fbOut = op;
	});
	carriers.sort((a, b) => a - b);
	return { carriers, links, feedback: fbIn && fbOut ? [fbOut, fbIn] : null };
}

// Rows: a carrier 0, a modulator one above the highest it modulates.
// Columns: from each carrier (OP1 side first) up through its modulators,
// a modulator of none in the next column, any other over the middle of its
// own; one shared by several (as OP6 in 22) over the middle of them.
export function place(g) {
	const mods = op => g.links.filter(([, t]) => t === op).map(([m]) => m).sort((a, b) => a - b);
	const targets = op => g.links.filter(([m]) => m === op).map(([, t]) => t);
	const row = {};
	const rowOf = op => row[op] ??= targets(op).length ? 1 + Math.max(...targets(op).map(rowOf)) : 0;
	for (let op = 1; op <= 6; op++) rowOf(op);
	const col = {};
	let next = 0;
	const visit = op => {
		const own = mods(op).filter(m => !(m in col) && targets(m).length === 1);
		for (const m of own) visit(m);
		col[op] = own.length ? own.reduce((s, m) => s + col[m], 0) / own.length : next++;
	};
	for (const c of g.carriers) visit(c);
	// the shared modulators (lowest row first): over their targets. (None
	// of the 32 is modulated itself.)
	const shared = [1, 2, 3, 4, 5, 6].filter(op => !(op in col)).sort((a, b) => row[a] - row[b]);
	for (const op of shared) col[op] = targets(op).reduce((s, t) => s + col[t], 0) / targets(op).length;
	const out = {};
	for (let op = 1; op <= 6; op++) out[op] = { x: col[op], y: row[op] };
	return out;
}

const Svg = 'http://www.w3.org/2000/svg';
const make = (tag, attrs = {}, parent) => {
	const e = document.createElementNS(Svg, tag);
	for (const [k, v] of Object.entries(attrs)) e.setAttribute(k, v);
	if (parent) parent.append(e);
	return e;
};
const Box = 20, Step = { x: 32, y: 30 }, Pad = 12;

export function algorithmWidget(engine, control, state, root) {
	const flags = a => [0, 1, 2, 3, 4, 5].map(o => engine._ed_algorithm_flags(a, o));
	const el = document.createElement('div');
	el.className = 'algorithm';
	const svg = make('svg', { role: 'img' });
	el.append(svg, control);
	const get = p => state.get(`${root}.${p}`);

	function draw() {
		const a = (get('algorithm') ?? 1) - 1;
		const g = graph(flags(a));
		const at = place(g);
		const cols = Math.max(...Object.values(at).map(p => p.x)) + 1;
		const rows = Math.max(...Object.values(at).map(p => p.y)) + 1;
		const w = Pad * 2 + (cols - 1) * Step.x + Box + 14, h = Pad + (rows - 1) * Step.y + Box + 14;
		svg.setAttribute('viewBox', `0 0 ${w} ${h}`);
		svg.setAttribute('width', w);
		svg.setAttribute('height', h);
		svg.setAttribute('aria-label', `Algorithm ${a + 1}: carriers ${g.carriers.join(', ')}`);
		svg.replaceChildren();
		const cx = op => Pad + at[op].x * Step.x + Box / 2;
		const top = op => Pad + (rows - 1 - at[op].y) * Step.y;
		const lines = make('g', { class: 'links' }, svg);
		for (const [m, t] of g.links) {
			const x1 = cx(m), y1 = top(m) + Box, x2 = cx(t), y2 = top(t);
			const ym = y2 - (Step.y - Box) / 2;
			make('path', { d: `M${x1},${y1}V${ym}H${x2}V${y2}` }, lines);
		}
		// the output: under the carriers
		const out = top(g.carriers[0]) + Box + 7;
		const xs = g.carriers.map(cx);
		make('path', { class: 'out', d: g.carriers.map(c => `M${cx(c)},${top(c) + Box}V${out}`).join('')
			+ `M${Math.min(...xs)},${out}H${Math.max(...xs)}` }, lines);
		if (g.feedback) {
			const [f, t] = g.feedback;
			const x = Math.max(cx(f), cx(t)) + Box / 2 + 5;
			const y1 = top(f) + Box / 2, y2 = top(t) - 5;
			make('path', { class: 'fb', d: `M${cx(f) + Box / 2},${y1}H${x}V${y2}H${cx(t)}V${top(t)}` }, lines);
			const fb = make('text', { class: 'fbn', x: x + 3, y: y2 + 4 }, svg);
			fb.textContent = get('feedback') ?? 0;
		}
		for (let op = 1; op <= 6; op++) {
			const on = get(`ops.${op - 1}.on`) !== false;
			const box = make('g', { class: `op${g.carriers.includes(op) ? ' carrier' : ''}${on ? '' : ' off'}` }, svg);
			make('rect', { x: cx(op) - Box / 2, y: top(op), width: Box, height: Box, rx: 3 }, box);
			make('text', { x: cx(op), y: top(op) + Box / 2, dy: '0.35em', 'text-anchor': 'middle' }, box)
				.textContent = op;
		}
	}
	let queued = false;
	const redraw = () => {
		if (queued) return;
		queued = true;
		requestAnimationFrame(() => { queued = false; draw(); });
	};
	for (const p of ['algorithm', 'feedback', ...[0, 1, 2, 3, 4, 5].map(i => `ops.${i}.on`)])
		state.watch(`${root}.${p}`, redraw);
	draw();
	return el;
}
