// The sliders' tooltip: a browser's own (title) is plain text, and this
// one has parts. One element, shown over whatever is under the pointer
// after a pause, as a title's is; gone when the pointer moves off, presses
// or a key is pressed.
//
//   tip(el, parts)   el's tooltip, now or for next time: { name (bold, at
//                    the top), text (lines), foot (after a gap, dim) },
//                    each optional; or null for none
//
// What it says is el's aria-description too, for a screen reader.

const Delay = 600;		// ms, as a title's
const tips = new WeakMap();
let box, timer, over;

function install() {
	box = document.createElement('div');
	box.className = 'tip';
	box.hidden = true;
	document.body.append(box);
	const hide = () => { clearTimeout(timer); box.hidden = true; };
	document.addEventListener('pointerover', e => {
		const el = e.target.closest?.('[data-tip]');
		if (el === over) return;
		hide();
		over = el;
		if (!el) return;
		const { clientX: x, clientY: y } = e;
		timer = setTimeout(() => show(el, x, y), Delay);
	});
	document.addEventListener('pointermove', e => {
		if (over && box.hidden) {
			clearTimeout(timer);
			const { clientX: x, clientY: y } = e, el = over;
			timer = setTimeout(() => show(el, x, y), Delay);
		}
	});
	document.addEventListener('pointerdown', () => { hide(); over = null; }, true);
	document.addEventListener('keydown', hide, true);
	document.addEventListener('scroll', hide, true);
}

function show(el, x, y) {
	const p = tips.get(el);
	if (!p || !el.isConnected) return;
	const part = (tag, cls, text) => {
		const e = document.createElement(tag);
		if (cls) e.className = cls;
		e.textContent = text;
		return e;
	};
	box.replaceChildren(...[
		p.name && part('b', 'name', p.name),
		p.text && part('div', 'text', p.text),
		p.foot && part('div', 'foot', p.foot),
	].filter(Boolean));
	box.hidden = false;
	// under and right of the pointer, kept on the screen
	const r = box.getBoundingClientRect();
	const left = Math.min(x + 12, innerWidth - r.width - 4);
	const top = y + 20 + r.height > innerHeight ? y - r.height - 8 : y + 20;
	box.style.left = `${Math.max(4, left)}px`;
	box.style.top = `${Math.max(4, top)}px`;
}

export function tip(el, parts) {
	if (!box) install();
	el.removeAttribute('title');
	if (!parts) {
		tips.delete(el);
		delete el.dataset.tip;
		el.removeAttribute('aria-description');
		return;
	}
	tips.set(el, parts);
	el.dataset.tip = '';
	el.setAttribute('aria-description', [parts.name, parts.text, parts.foot].filter(Boolean).join('. '));
}
