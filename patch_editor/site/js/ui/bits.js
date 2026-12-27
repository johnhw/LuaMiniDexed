// A choice that is really a few switches: its place among its choices, from 0, is a sum of bits, and those after all
// the sums are each alone (the waves of the C64's chip: triangle, saw and pulse, any together, or noise). A button for
// each; none pressed is the first choice.
//
//   bits(spec, state, path) -> element     spec: slider.js's label, default, hint; choices, the values; bits, alone:
//                      what the buttons say, in their order

import { luaName, oscAddress } from '../names.js';
import { endRun } from './slider.js';
import { tip } from './tip.js';

export const bitOn = (at, i, n) => (i < n ? at < 1 << n && !!(at & 1 << i) : at === (1 << n) + i - n);
// where the choice is once button i of n bits (and more alone) is pressed, from where it is at
export const pressed = (at, i, n) => (i < n ? (at < 1 << n ? at ^ 1 << i : 1 << i) : bitOn(at, i, n) ? 0 : (1 << n) + i - n);

export function bits(spec, state, path) {
	const n = spec.bits.length, el = document.createElement('div'), label = document.createElement('span'), cells = document.createElement('div');
	el.className = 'slider choice expand bits';
	el.dataset.path = path;
	el.setAttribute('role', 'group');
	el.setAttribute('aria-label', spec.label);
	label.className = 'label';
	label.textContent = spec.label;
	cells.className = 'cells';
	const place = () => spec.choices.indexOf(state.get(path) ?? spec.default);
	const buttons = [...spec.bits, ...spec.alone ?? []].map((text, i) => {
		const b = document.createElement('span');
		b.className = 'cell';
		b.textContent = text;
		b.tabIndex = 0;
		b.setAttribute('role', 'button');
		const press = () => { endRun(); state.set(path, spec.choices[pressed(Math.max(0, place()), i, n)]); };
		b.addEventListener('click', press);
		b.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); press(); } });
		cells.append(b);
		return b;
	});
	el.append(label, cells);
	const name = luaName(path);
	tip(el, { name, text: [spec.label, 'Any of the first together', spec.hint].filter(Boolean).join('\n'), foot: name && `OSC ${oscAddress(name)}` });
	const show = () => {
		const at = place();
		buttons.forEach((b, i) => {
			b.classList.toggle('on', at >= 0 && bitOn(at, i, n));
			b.setAttribute('aria-pressed', at >= 0 && bitOn(at, i, n));
		});
		el.classList.toggle('changed', at !== spec.choices.indexOf(spec.default));
	};
	state.watch(path, show);
	show();
	return el;
}
