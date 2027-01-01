// The slider: one control for every value, after Blender's.
//
//   drag            change it (Shift: finer, Ctrl: in coarse steps)
//   click           type a value (expr.js: "64", "+5", "*2", "2.5k")
//                   (nothing: the default); a choice: that one, or a menu
//                   if they are not shown
//   double-click    the default
//   Ctrl+wheel      a step (Ctrl+Shift: 10)
//   arrows          a step (Ctrl: 10); Home, End: the ends
//   Backspace       the default
//   a digit         start typing; Tab, when typing, goes on to the next
//
// A range of 64 or more steps slides as if continuous; a smaller one, and
// every choice, steps by detents. A drag, or a run of wheel or key steps,
// is one undo step.
//
// slider(spec, state, path) makes one, bound to state.get(path). spec:
//   label            what it is called
//   min, max         the range (choices: from their number)
//   step             a value's step (default 1); with log, a ratio
//   default          its value at first, and on double-click
//   unit             shown after the value: "ms", "Hz", "dB"
//   log              steps multiply (frequencies, times)
//   least            the least value but 0, which means something else (a
//                    tempo's: "not set"): none between
//   choices          names of the values 0, 1, ...; or of values, a
//                    value for each choice. A value
//                    the state holds that is none of them (a table, a name
//                    a script gave) shows as "custom", which is not offered
//   custom           choices: how to show a value that is none of them (value)
//   format           how to show it: a name in formats.js ("pan": L 20,
//                    C, R 20), or a function (value, get); undefined from
//                    it: as with none
//   get              get(path) for the format: another value it reads
//   depends          the state's paths of those, to show it again when
//                    they change
//   toggle           two choices: one button, filled when on
//   labels           a toggle's text when off and when on (["Off", "On"]);
//                    else it shows label
//   expand           choices: each shown, as a button (true), or a menu
//                    (false); unset, each is shown if they fit (Shown).
//                    Buttons too narrow for their names, at the width the
//                    slider has now, are a menu until it is wider.
//   hint             more, for its tooltip
//   target           its name on the Pi, at the top of its tooltip (tip.js),
//                    in bold (its OSC address at the foot); default
//                    names.js's for path (null: none)

import { parse, shownBy } from './expr.js';
import { Formats } from './formats.js';
import { clamp } from '../util.js';
import { luaName, oscAddress } from '../names.js';
import { tip } from './tip.js';

const Continuous = 64;		// steps from which a range slides freely
const Coarse = 10;		// steps a Ctrl step takes
const Custom = 'custom';	// a choice's value that is none of them

// choices shown as buttons, not a menu, if there are no more than Count
// and their names, together, have no more than Letters letters
const Shown = { Count: 8, Letters: 24 };

// how many decimals a step has (0.01: 2)
const decimals = x => {
	const s = String(x);
	return s.includes('.') ? s.length - s.indexOf('.') - 1 : 0;
};
// A run of wheel or key steps, as one undo step, ended by a pause or by
// any other gesture on any slider
let ending = null;
export const endRun = () => { if (ending) ending(); };

const pretty = name => String(name).replace(/_/g, ' ');

// n, or what a move to it comes to if it is between 0 and least: a step (by: its direction) goes over
// them, anything else to the nearer
export function overGap(n, least, by) {
	if (!least || n <= 0 || n >= least) return n;
	return (by ? by > 0 : n >= least / 2) ? least : 0;
}

export function slider(spec, state, path) {
	const choices = spec.choices ?? null;
	const min = choices ? 0 : spec.min;
	const max = choices ? choices.length - 1 : spec.max;
	const step = spec.step ?? 1;
	const log = !!spec.log && !choices;
	const steps = choices ? max : log ? Math.round(Math.log(max / min) / Math.log(step))
		: Math.round((max - min) / step);
	const continuous = !choices && steps >= Continuous;
	const signed = !choices && min < 0 && max > 0;
	const def = spec.default ?? min;
	const expand = !!choices && !spec.toggle && (spec.expand ?? (choices.length <= Shown.Count
		&& choices.reduce((n, c) => n + String(c).length, 0) <= Shown.Letters));

	// the state's value to and from a number in min..max
	const values = spec.values;
	// (-1: none of the choices)
	const toNumber = v => (values ? values.indexOf(v) : v);
	const fromNumber = n => (values ? values[n] : n);
	const toggle = !!spec.toggle && !!choices && choices.length === 2;
	const shownAs = typeof spec.format === 'function' ? spec.format : Formats[spec.format];

	// a number's position along the bar, 0..1, and back
	const toT = n => max === min ? 0 : log ? Math.log(n / min) / Math.log(max / min) : (n - min) / (max - min);
	const fromT = t => log ? min * Math.pow(max / min, t) : min + t * (max - min);

	// a number's detent, 0..steps, and back
	const index = n => choices ? n : Math.round(log ? Math.log(n / min) / Math.log(step) : (n - min) / step);
	const at = i => choices ? i : log ? min * Math.pow(step, i) : min + i * step;

	function quantise(n) {
		n = clamp(n, min, max);
		if (log) return clamp(Number(n.toPrecision(3)), min, max);
		const q = min + Math.round((n - min) / step) * step;
		return clamp(Number(q.toFixed(decimals(step))), min, max);
	}

	let by = 1;			// (a number as shown, and typed, is so many times that kept: per cent)
	function format(n) {
		if (choices) return n < 0 ? spec.custom?.(state.get(path)) ?? Custom : pretty(choices[n]);
		const shown = shownAs?.(n, spec.get);
		if (shown !== undefined) {
			by = shownBy(shown, max);
			return shown;
		}
		let text, unit = spec.unit ?? '';
		if (log) {
			let x = n;
			if (unit === 'Hz' && x >= 1000) { x /= 1000; unit = 'kHz'; }
			else if (unit === 'ms' && x >= 1000) { x /= 1000; unit = 's'; }
			text = x.toFixed(x < 10 ? 2 : x < 100 ? 1 : 0);
		} else {
			text = n.toFixed(decimals(step));
		}
		if (signed && n > 0) text = '+' + text;
		return unit ? `${text} ${unit}` : text;
	}

	// ---- the element ----
	const el = document.createElement('div');
	el.className = 'slider' + (choices ? ' choice' : '') + (continuous ? '' : ' detents')
		+ (expand ? ' expand' : '') + (toggle ? ' toggle' : '');
	el.tabIndex = 0;
	el.setAttribute('role', 'slider');
	el.setAttribute('aria-label', spec.label);
	el.dataset.path = path;
	el.setAttribute('aria-valuemin', min);
	el.setAttribute('aria-valuemax', max);
	// the tooltip: its name on the Pi (a script's), what it is, and its OSC
	// address
	const target = spec.target === undefined ? luaName(path) : spec.target;
	const tipOf = text => ({ name: target, text: text.filter(Boolean).join('\n'),
		foot: target && `OSC ${oscAddress(target)}` });
	tip(el, tipOf([
		spec.label + (choices ? '' : `: ${format(min)} to ${format(max)}`) + `, default ${format(toNumber(def))}`,
		spec.hint,
	]));

	const fill = document.createElement('div');
	fill.className = 'fill';
	const label = document.createElement('span');
	label.className = 'label';
	label.textContent = spec.label;
	const value = document.createElement('span');
	value.className = 'value';
	el.append(fill);

	let cells = [];
	if (expand) {
		// each choice a button, the chosen one filled
		const row = document.createElement('div');
		row.className = 'cells';
		cells = choices.map((c, i) => {
			const b = document.createElement('span');
			b.className = 'cell';
			b.textContent = pretty(c);
			b.dataset.i = i;
			row.append(b);
			return b;
		});
		el.append(label, row, value);
		tip(el, tipOf([spec.label, spec.hint]));
		// a menu while the buttons do not fit
		const fit = () => {
			el.classList.remove('squeezed');
			if (cells.some(c => c.scrollWidth > c.clientWidth + 1)) el.classList.add('squeezed');
			show();
		};
		new ResizeObserver(fit).observe(el);
	} else if (toggle) {
		el.append(label);
	} else {
		if (!continuous && steps <= 48) {
			// the detents
			const ticks = document.createElement('div');
			ticks.className = 'ticks';
			const cellsOf = choices ? steps + 1 : steps;	// (a choice: between cells)
			for (let i = 1; i < cellsOf; i++) {
				const t = document.createElement('i');
				t.style.left = `${100 * i / cellsOf}%`;
				ticks.append(t);
			}
			el.append(ticks);
		}
		el.append(label, value);
	}
	if (signed) {
		// where 0 is
		const zero = document.createElement('div');
		zero.className = 'zero';
		zero.style.left = `${100 * toT(0)}%`;
		el.append(zero);
	}

	// (a value not set is its default)
	const number = () => { const v = state.get(path); return toNumber(v === undefined ? def : v); };
	const set = (n, by) => state.set(path, fromNumber(overGap(quantise(n), spec.least, by)));

	function show() {
		const n = number();
		const t = toT(n);
		if (expand && !el.classList.contains('squeezed')) {
			fill.style.width = '0';
		} else if (toggle) {
			fill.style.left = '0';
			fill.style.width = n > 0 ? '100%' : '0';
			if (spec.labels) label.textContent = spec.labels[n > 0 ? 1 : 0];
		} else if (choices) {
			// the chosen choice's cell
			const w = 100 / (max + 1);
			fill.style.left = `${n * w}%`;
			fill.style.width = n < 0 || max === 0 ? '0' : `${w}%`;
		} else {
			const t0 = signed ? toT(0) : 0;
			fill.style.left = `${100 * Math.min(t, t0)}%`;
			fill.style.width = `${100 * Math.abs(t - t0)}%`;
		}
		cells.forEach((c, i) => c.classList.toggle('on', i === n));
		value.textContent = format(n);
		el.classList.toggle('changed', n !== toNumber(def));
		el.setAttribute('aria-valuenow', n);
		el.setAttribute('aria-valuetext', format(n));
	}
	state.watch(path, show);
	for (const p of spec.depends ?? []) state.watch(p, show);

	// ---- a step, as wheel and keys take it ----
	let burst = null;
	function stopRun() {
		clearTimeout(burst);
		burst = null;
		ending = null;
		state.end();
	}
	function stepBy(k) {
		// a run of steps, with no more than 0.7 s between, is one undo step
		if (ending !== stopRun) { endRun(); state.begin(spec.label); ending = stopRun; }
		clearTimeout(burst);
		burst = setTimeout(stopRun, 700);
		const n = number();
		set(log ? n * Math.pow(step, k) : choices ? n + k : n + k * step, k);
	}
	function to(n) {
		endRun();
		set(n);
	}

	// ---- dragging ----
	let drag = null, clickTimer = null;
	el.addEventListener('pointerdown', e => {
		// (a second finger on it is not a drag: the first one's step would stay open for good)
		if (drag || e.button !== 0 || el.classList.contains('editing')) return;
		e.preventDefault();
		el.focus();
		el.setPointerCapture(e.pointerId);
		drag = { by: e.pointerId, was: state.get(path), x0: e.clientX, x: e.clientX, moved: false, t: toT(number()), acc: 0, i: index(number()) };
		if (expand) {
			const c = e.target.closest('.cell');
			if (c) drag.cell = +c.dataset.i;
		}
	});
	el.addEventListener('pointermove', e => {
		if (e.pointerId !== drag?.by) return;
		const dx = e.clientX - drag.x;
		if (!drag.moved) {
			if (Math.abs(e.clientX - drag.x0) < 4) return;
			drag.moved = true;
			endRun();
			el.classList.add('dragging');
			state.begin(spec.label);
		}
		drag.x = e.clientX;
		const width = el.clientWidth;
		if (continuous) {
			drag.t = clamp(drag.t + dx / width * (e.shiftKey ? 0.1 : 1), 0, 1);
			let n = fromT(drag.t);
			if (e.ctrlKey) {
				n = log ? fromT(Math.round(drag.t * 24) / 24)
					: min + Math.round((n - min) / (Coarse * step)) * Coarse * step;
			}
			set(n);
		} else {
			// a detent each so many pixels (Shift: three times as many)
			const px = clamp(width / (steps + 1), 8, 32) * (e.shiftKey ? 3 : 1);
			drag.acc += dx;
			const k = Math.trunc(drag.acc / px);
			if (k) {
				drag.acc -= k * px;
				drag.i = clamp(drag.i + k, 0, steps);
				set(at(drag.i));
			}
		}
	});
	function release(e) {
		if (e.pointerId !== drag?.by) return;
		const d = drag;
		drag = null;
		el.classList.remove('dragging');
		if (el.hasPointerCapture?.(e.pointerId)) el.releasePointerCapture(e.pointerId);
		if (d.moved) {
			// (the browser took a finger's move for the page's scroll)
			if (e.type === 'pointercancel') state.set(path, d.was);
			state.end();
			return;
		}
		if (e.type === 'pointercancel') return;
		click(d, e.pointerType === 'touch');
	}
	el.addEventListener('pointerup', release);
	el.addEventListener('pointercancel', release);

	function click(d, touch) {
		if (choices && d.cell !== undefined) return to(d.cell);
		if (choices && max === 1) return to(1 - number());
		if (expand && !el.classList.contains('squeezed')) return;
		if (choices) return menu();
		clearTimeout(clickTimer);
		// (a phone shows its keyboard only for a focus in the touch itself)
		if (touch) return edit();
		// typing waits for a double-click's second click
		clickTimer = setTimeout(() => edit(), 250);
	}
	el.addEventListener('dblclick', e => {
		e.preventDefault();
		clearTimeout(clickTimer);
		closeMenu();
		to(toNumber(def));
	});

	// ---- the wheel: a step a notch (a touchpad's small moves add up) ----
	let wheel = 0;
	el.addEventListener('wheel', e => {
		// (without Ctrl, the wheel scrolls the page)
		if (!e.ctrlKey || el.classList.contains('editing')) return;
		e.preventDefault();
		const d = e.deltaY || e.deltaX;
		wheel -= e.deltaMode === 0 ? d : d * 50;
		if (Math.abs(wheel) >= 50) {
			stepBy(Math.sign(wheel) * (e.shiftKey ? Coarse : 1));
			wheel = 0;
		}
	}, { passive: false });

	// ---- keys ----
	el.addEventListener('keydown', e => {
		if (el.classList.contains('editing')) return;
		const coarse = e.ctrlKey || e.key === 'PageUp' || e.key === 'PageDown' ? Coarse : 1;
		switch (e.key) {
		case 'ArrowRight': case 'ArrowUp': case 'PageUp': stepBy(coarse); break;
		case 'ArrowLeft': case 'ArrowDown': case 'PageDown': stepBy(-coarse); break;
		case 'Home': to(min); break;
		case 'End': to(max); break;
		case 'Backspace': case 'Delete': to(toNumber(def)); break;
		case 'Enter': case 'F2': case ' ':
			if (choices && max === 1) to(1 - number());
			else if (choices) menu();
			else edit();
			break;
		default:
			if (!choices && /^[-+*/.\d]$/.test(e.key) && !e.ctrlKey && !e.metaKey && !e.altKey) {
				edit(e.key);
				break;
			}
			return;
		}
		e.preventDefault();
	});

	// ---- typing a value ----
	function edit(initial) {
		if (choices || el.classList.contains('editing')) return;
		el.classList.add('editing');
		const input = document.createElement('input');
		input.className = 'edit';
		input.spellcheck = false;
		if (min >= 0) input.inputMode = 'decimal';	// (a phone's number keys: no minus)
		const n = number();
		input.value = initial ?? (shownAs?.units ? shownAs(n, spec.get) : log ? String(n) : by > 1 ? String(+(n * by).toFixed(2)) : n.toFixed(decimals(step)));
		const opened = input.value;
		el.append(input);
		input.focus();
		if (initial === undefined) input.select();
		let done = false;
		function finish(commit, next) {
			if (done) return true;
			if (commit && !(shownAs?.units && input.value === opened && initial === undefined)) {	// (as shown is rounded)
				let v;
				try {
					v = input.value.trim() === '' ? toNumber(def) : shownAs?.typed ? shownAs.typed(input.value, number()) : parse(input.value, number() * by, by > 1 ? '%' : spec.unit ?? '') / by;
				} catch (err) {
					input.classList.remove('bad');
					void input.offsetWidth;		// (the shake again)
					input.classList.add('bad');
					input.title = err.message;
					if (next !== 'blur') return false;
					commit = false;
				}
				if (commit) to(v);
			}
			done = true;
			input.remove();
			el.classList.remove('editing');
			if (next === 1 || next === -1) {
				const all = [...document.querySelectorAll('.slider:not(.choice)')].filter(s => s.getClientRects().length);	// (those shown)
				const other = all[all.indexOf(el) + next];
				if (other) { other.focus(); other.dispatchEvent(new CustomEvent('edit')); }
			} else if (next !== 'blur') {
				el.focus();
			}
			return true;
		}
		input.addEventListener('keydown', e => {
			e.stopPropagation();
			if (e.key === 'Enter') { e.preventDefault(); finish(true); }
			else if (e.key === 'Escape') { e.preventDefault(); finish(false); }
			else if (e.key === 'Tab') { e.preventDefault(); finish(true, e.shiftKey ? -1 : 1); }
		});
		input.addEventListener('blur', () => finish(true, 'blur'));
		input.addEventListener('pointerdown', e => e.stopPropagation());
		input.addEventListener('dblclick', e => e.stopPropagation());
	}
	el.addEventListener('edit', () => edit());

	// ---- the menu of choices ----
	let open = null;
	function closeMenu() {
		if (!open) return;
		const m = open;
		open = null;
		m.remove();
		document.removeEventListener('pointerdown', outside, true);
		el.classList.remove('menuopen');
	}
	function outside(e) {
		if (open && !open.contains(e.target) && !el.contains(e.target)) closeMenu();
	}
	function menu() {
		if (open) return closeMenu();
		const m = document.createElement('ul');
		m.className = 'menu';
		m.setAttribute('role', 'menu');		// (its keys are no notes: keys.js)
		m.tabIndex = -1;
		let hi = number();
		const items = choices.map((c, i) => {
			const li = document.createElement('li');
			li.textContent = pretty(c);
			li.addEventListener('pointerdown', e => e.preventDefault());
			li.addEventListener('click', () => { to(i); closeMenu(); el.focus(); });
			li.addEventListener('pointerenter', () => { hi = i; light(); });
			m.append(li);
			return li;
		});
		const light = () => items.forEach((li, i) => {
			li.classList.toggle('hi', i === hi);
			li.classList.toggle('on', i === number());
		});
		light();
		const r = el.getBoundingClientRect();
		m.style.left = `${r.left + scrollX}px`;
		m.style.top = `${r.bottom + scrollY + 2}px`;
		m.style.minWidth = `${r.width}px`;
		document.body.append(m);
		open = m;
		el.classList.add('menuopen');
		m.focus();
		m.addEventListener('keydown', e => {
			if (!(e.ctrlKey || e.metaKey || e.altKey)) e.stopPropagation();	// (nor is its Esc the panic)
			if (e.key === 'ArrowDown') hi = Math.min(max, hi + 1);
			else if (e.key === 'ArrowUp') hi = Math.max(0, hi - 1);
			else if (e.key === 'Enter' || e.key === ' ') { to(hi); closeMenu(); el.focus(); }
			else if (e.key === 'Escape' || e.key === 'Tab') { closeMenu(); el.focus(); }
			else if (e.key.length === 1) {
				// the next choice that starts with the letter
				const k = e.key.toLowerCase();
				for (let j = 1; j <= max + 1; j++) {
					const i = (hi + j) % (max + 1);
					if (pretty(choices[i]).toLowerCase().startsWith(k)) { hi = i; break; }
				}
			} else return;
			e.preventDefault();
			light();
		});
		m.addEventListener('focusout', e => { if (!m.contains(e.relatedTarget)) closeMenu(); });
		setTimeout(() => document.addEventListener('pointerdown', outside, true));
	}

	show();
	return el;
}
