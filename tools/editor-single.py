#!/usr/bin/env python3
"""editor-single.py: the patch editor as one HTML file a page, to open from a disk with no web server.

Usage: tools/editor-single.py [SITE] [OUT]
  SITE  the editor's site (default patch_editor/site)
  OUT   the folder for the pages (default patch_editor/out): minidexed-editor.html, the editor, and
        minidexed-live.html, the live page, each linking to the other

Each page holds every file of SITE, and a loader that, before the page's modules run, serves them from
there: the modules through an import map (each relative import, import.meta.url and import() taken as
from the file's own place), fetch() of a file of SITE, and the audio worklet's modules (a worklet has no
import map: its imports are its files' own data: URLs). The pages' CSS is put in, with its fonts. Nothing in
SITE changes for it, and nothing is built: it is SITE as it is, so make the engine first if its sound
changed (patch_editor/wasm/build.sh). A module that reaches a file another way than these needs a line
here: tools/editor-single.py's test (tests/host/editorsingle.sh) loads each module's text as the loader
changes it.
"""
import base64, json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
PAGES = {"index.html": "minidexed-editor.html", "live.html": "minidexed-live.html"}

# The loader, run first: FILES is { path: base64 } (paths from SITE's top, with /)
LOADER = r"""
(() => {
const files = JSON.parse(document.getElementById('mdx-files').textContent);
const base = new URL('.', location.href).href;          // SITE's top is this page's folder
const types = { js: 'text/javascript', mjs: 'text/javascript', json: 'application/json', html: 'text/html',
	css: 'text/css', wasm: 'application/wasm', svg: 'image/svg+xml', txt: 'text/plain' };
const type = p => types[p.split('.').pop()] || 'application/octet-stream';
const bytes = p => Uint8Array.from(atob(files[p]), c => c.charCodeAt(0));
const text = p => new TextDecoder().decode(bytes(p));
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
document.currentScript.after(map);

const realFetch = window.fetch.bind(window);
window.fetch = (input, init) => {
	const p = pathOf(input instanceof Request ? input.url : String(input));
	return p !== null && p in files ? Promise.resolve(new Response(bytes(p), { headers: { 'Content-Type': type(p) } }))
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
})();
"""


def main():
    repo = os.path.dirname(HERE)
    site = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(repo, "patch_editor/site"))
    out = os.path.abspath(sys.argv[2] if len(sys.argv) > 2 else os.path.join(repo, "patch_editor/out"))
    files = {}
    for root, dirs, names in os.walk(site):
        dirs.sort()
        for n in sorted(names):
            path = os.path.join(root, n)
            with open(path, "rb") as f:
                files[os.path.relpath(path, site).replace(os.sep, "/")] = base64.b64encode(f.read()).decode()
    os.makedirs(out, exist_ok=True)
    for page, name in PAGES.items():
        with open(os.path.join(out, name), "w", encoding="utf-8") as f:
            f.write(single(site, page, files))
        print(f"editor-single: {os.path.join(out, name)}")


def css(site, path):
    """the stylesheet, its url()s (the fonts) as data: URLs"""
    with open(os.path.join(site, path), encoding="utf-8") as f:
        text = f.read()

    def font(m):
        target = os.path.normpath(os.path.join(os.path.dirname(path), m.group(2)))
        with open(os.path.join(site, target), "rb") as f:
            kind = {"woff2": "font/woff2", "ttf": "font/ttf", "woff": "font/woff"}.get(target.rsplit(".", 1)[-1], "application/octet-stream")
            return f'url("data:{kind};base64,{base64.b64encode(f.read()).decode()}")'
    return re.sub(r'url\((["\']?)(?!data:)([^"\')]+)\1\)', font, text)


def single(site, page, files):
    with open(os.path.join(site, page), encoding="utf-8") as f:
        html = f.read()
    html = re.sub(r'<link rel="modulepreload"[^>]*>\n?', "", html)
    html = re.sub(r'<link rel="stylesheet" href="([^"]+)">',
                  lambda m: "<style>\n" + css(site, m.group(1)) + "</style>", html)
    # (the module, by its relative name: the import map has it, whole)
    html = re.sub(r'<script type="module" src="([^"]+)"></script>',
                  lambda m: f'<script type="module">import "./{m.group(1)}";</script>', html)
    for p, name in PAGES.items():
        html = html.replace(f'href="{p}"', f'href="{name}"')
    # (before anything else in the head: the import map must come before the first module)
    data = json.dumps(files, separators=(",", ":")).replace("</", "<\\/")
    head = (f'<script type="application/json" id="mdx-files">{data}</script>\n'
            f"<script>{LOADER}</script>\n")
    if "<head>" not in html:
        sys.exit(f"editor-single: {page} has no <head>")
    return html.replace("<head>", "<head>\n" + head, 1)


if __name__ == "__main__":
    main()
