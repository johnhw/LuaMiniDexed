// el.js: an element made: el(tag, className, ...content), content: elements or texts
export const el = (tag, className, ...content) => {
	const e = document.createElement(tag);
	if (className) e.className = className;
	e.append(...content);
	return e;
};
