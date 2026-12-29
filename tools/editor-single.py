#!/usr/bin/env python3
"""editor-single.py: the patch editor as one HTML file a page, to open from a disk with no web server.

Usage: tools/editor-single.py [SITE] [OUT]
  SITE  the editor's site (default patch_editor/site)
  OUT   the folder for the pages (default patch_editor/out): minidexed-editor.html, the editor, and
        minidexed-live.html, the live page, each linking to the other

It is SITE as it is, so it is run after each thing that makes a file of SITE: patch_editor/wasm/build.sh and
tools/generate.lua do so. After an edit in SITE by hand, run it.

Each page holds the files of SITE that it uses, in one gzip archive (what repeats from one file to the next is there once), in
base64: a page is text, and a browser reads base64 at once. An archive is a line of JSON, [[path, length], ...], then the files.
Sound (.sf2) is stored as the difference of each 16-bit word from the last, the low bytes and then the high: a sixth smaller.
The page's loader unpacks it, then puts in the CSS (with its fonts), and serves the files to the page's modules from there:
the modules through an import map (each relative import, import.meta.url and import() taken as
from the file's own place), fetch() of a file of SITE, and the audio worklet's modules (a worklet has no
import map: its imports are its files' own data: URLs). A module that reaches a file another way than these needs a line
here: patch_editor/tests/single.test.mjs loads each module's text as the loader changes it. The page is hidden until then, and
says so in a browser that cannot unpack (before Chrome 80, Firefox 113, Safari 16.4).
"""
import array, base64, gzip, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
# Each page: the file it becomes, and what it has of SITE (None: all but the pages, the CSS and its fonts, which are put in)
PAGES = {"index.html": ("minidexed-editor.html", None), "live.html": ("minidexed-live.html", ["schema.json", "fonts/OFL.txt", "fonts/Inter-OFL.txt"])}
Style = "page.css"		# (in an archive: the page's stylesheets, one after another)

# The loader, at the page's end
LOADER = r"""
window.mdxLoaded = (async () => {
const packed = document.getElementById('mdx-files'), realFetch = window.fetch.bind(window);
const files = {};
try {
	const stream = (await realFetch('data:;base64,' + packed.textContent)).body.pipeThrough(new DecompressionStream('gzip'));
	const all = new Uint8Array(await new Response(stream).arrayBuffer());
	const head = all.indexOf(10);
	let at = head + 1;
	for (const [p, n] of JSON.parse(new TextDecoder().decode(all.subarray(0, head)))) files[p] = all.subarray(at, at += n);
} catch (e) {
	document.getElementById('mdx-wait').remove();
	document.body.textContent = 'This browser cannot unpack the page: it needs Chrome or Edge 80, Firefox 113 or Safari 16.4, or newer. (' + e + ')';
	throw e;
}
packed.remove();
// (sound: each 16-bit word from its difference from the last)
for (const p in files) if (p.endsWith('.sf2')) {
	const d = files[p], n = d.length >> 1, o = files[p] = new Uint8Array(d.length);
	for (let i = 0, v = 0; i < n; i++) { v += d[i] | d[n + i] << 8; o[2 * i] = v; o[2 * i + 1] = v >> 8; }
	if (d.length & 1) o[2 * n] = d[2 * n];
}
const base = new URL('.', location.href).href;          // SITE's top is this page's folder
const types = { js: 'text/javascript', mjs: 'text/javascript', json: 'application/json', html: 'text/html',
	css: 'text/css', wasm: 'application/wasm', svg: 'image/svg+xml', txt: 'text/plain' };
const type = p => types[p.split('.').pop()] || 'application/octet-stream';
const text = p => new TextDecoder().decode(files[p]);
const pathOf = url => {
	const u = new URL(url, location.href).href.split(/[?#]/)[0];
	return u.startsWith(base) ? decodeURIComponent(u.slice(base.length)) : null;
};
const isModule = p => /\.m?js$/.test(p);
// A module's text, as from its own place: relative imports made whole, import.meta.url its URL, import() from there
const rewrite = p => {
	const self = base + p;
	return text(p)
		.replace(/(\b(?:from|import)\s*)(['"])(\.{1,2}\/[^'"]+)\2/g, (m, k, q, s) => k + q + new URL(s, self).href + q)
		.replace(/\bimport\.meta\.url\b/g, JSON.stringify(self))
		.replace(/\bimport\(/g, '__mdxImport(' + JSON.stringify(self) + ', ');
};
globalThis.__mdxImport = (from, s) => import(new URL(s, from).href);
const blob = (s, t) => URL.createObjectURL(new Blob([s], { type: t }));
const imports = {};
for (const p in files) if (isModule(p)) imports[base + p] = blob(rewrite(p), 'text/javascript');
const map = document.createElement('script');
map.type = 'importmap';
map.textContent = JSON.stringify({ imports });
document.head.append(map);

window.fetch = (input, init) => {
	const p = pathOf(input instanceof Request ? input.url : String(input));
	return p !== null && p in files ? Promise.resolve(new Response(files[p], { headers: { 'Content-Type': type(p) } }))
		: realFetch(input, init);
};

// The worklet's modules: each imports the others' data: URLs (no import map there; and from a file:// page, a worklet
// may not load a blob: URL)
const dataURL = s => 'data:text/javascript;charset=utf-8,' + encodeURIComponent(s).replace(/'/g, '%27');	// (' ends the import's string)
const worklet = {};
const workletBlob = (p, seen = []) => {
	if (worklet[p]) return worklet[p];
	if (seen.includes(p)) throw new Error('editor-single: the worklet\'s modules import in a circle: ' + seen.concat(p).join(' > '));
	const s = rewrite(p).replace(/(\b(?:from|import)\s*)(['"])([^'"]+)\2/g, (m, k, q, u) => {
		const d = pathOf(u);
		return d !== null && d in files ? k + q + workletBlob(d, seen.concat(p)) + q : m;
	});
	return (worklet[p] = dataURL(s));
};
if (window.AudioWorklet) {
	const add = AudioWorklet.prototype.addModule;
	AudioWorklet.prototype.addModule = function (url, options) {
		const p = pathOf(String(url));
		return add.call(this, p !== null && p in files ? workletBlob(p) : url, options);
	};
}
const make = (tag, fields) => Object.assign(document.createElement(tag), fields);
document.head.prepend(make('style', { textContent: text('page.css') }));	// (before the page's own style, which has the last word)
document.getElementById('mdx-wait').remove();
document.head.append(make('script', { type: 'module', textContent: 'import "./' + packed.dataset.main + '";' }));
})();
"""


def main():
    repo = os.path.dirname(HERE)
    site = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(repo, "patch_editor/site"))
    out = os.path.abspath(sys.argv[2] if len(sys.argv) > 2 else os.path.join(repo, "patch_editor/out"))
    os.makedirs(out, exist_ok=True)
    for page, (name, uses) in PAGES.items():
        text = single(site, page, uses)
        with open(os.path.join(out, name), "w", encoding="utf-8") as f:
            f.write(text)
        print(f"editor-single: {os.path.join(out, name)} ({len(text) // 1024} KB)")


def read(site, path):
    with open(os.path.join(site, path), "rb") as f:
        return f.read()


def css(site, path):
    """the stylesheet, its url()s (the fonts) as data: URLs"""
    def font(m):
        target = os.path.normpath(os.path.join(os.path.dirname(path), m.group(2)))
        kind = {"woff2": "font/woff2", "ttf": "font/ttf", "woff": "font/woff"}.get(target.rsplit(".", 1)[-1], "application/octet-stream")
        return f'url("data:{kind};base64,{base64.b64encode(read(site, target)).decode()}")'
    return re.sub(r'url\((["\']?)(?!data:)([^"\')]+)\1\)', font, read(site, path).decode())


def modules(site, path, found):
    """the module and all that it imports by name, in found"""
    if path not in found:
        found[path] = True
        for m in re.finditer(r'\b(?:from|import)\s*["\'](\.{1,2}/[^"\']+)["\']', read(site, path).decode()):
            modules(site, os.path.normpath(os.path.join(os.path.dirname(path), m.group(1))).replace(os.sep, "/"), found)
    return found


def pack(files):
    """{ path: bytes } as one archive, text by text and sound by sound, so that like is near like"""
    names = sorted(files, key=lambda p: (p.rsplit(".", 1)[-1], p))

    def stored(p):
        b = files[p]
        if not p.endswith(".sf2"):
            return b
        words = array.array("H", b[:len(b) // 2 * 2])
        if sys.byteorder == "big":
            words.byteswap()
        steps = [(w - last) & 0xFFFF for w, last in zip(words, [0] + list(words))]
        return bytes(d & 0xFF for d in steps) + bytes(d >> 8 for d in steps) + b[len(b) // 2 * 2:]
    head = json.dumps([[p, len(files[p])] for p in names], separators=(",", ":")).encode()
    # (no time in it: the same site gives the same page)
    return base64.b64encode(gzip.compress(head + b"\n" + b"".join(stored(p) for p in names), 9, mtime=0)).decode()


def single(site, page, uses):
    html = read(site, page).decode()
    styles = []
    html = re.sub(r'<link rel="modulepreload"[^>]*>\n?', "", html)
    html = re.sub(r'<link rel="stylesheet" href="([^"]+)">\n?', lambda m: styles.append(css(site, m.group(1))) or "", html)
    main_module = re.search(r'<script type="module" src="([^"]+)"></script>\n?', html)
    if not main_module or "<head>" not in html or "</body>" not in html:
        sys.exit(f"editor-single: {page} has no <head>, </body> or module")
    html = html.replace(main_module.group(0), "")
    for p, (name, _) in PAGES.items():
        html = html.replace(f'href="{p}"', f'href="{name}"')
    if uses is None:
        uses = [os.path.relpath(os.path.join(root, n), site).replace(os.sep, "/") for root, _, names in os.walk(site) for n in names]
        uses = [p for p in uses if p not in PAGES and not p.endswith((".css", ".woff2", ".ttf", ".woff"))]
    files = {p: read(site, p) for p in [*modules(site, main_module.group(1), {}), *uses]}
    files[Style] = "\n".join(styles).encode()
    html = html.replace("<head>", '<head>\n<style id="mdx-wait">html { visibility: hidden; }</style>', 1)
    return html.replace("</body>", f'<script type="text/plain" id="mdx-files" data-main="{main_module.group(1)}">{pack(files)}</script>\n'
                                   f"<script>{LOADER}</script>\n</body>")


if __name__ == "__main__":
    main()
