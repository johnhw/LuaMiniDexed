#!/usr/bin/env python3
#
# Opens the patch editor: serves the site folder beside this file (or
# patch_editor/site in the source) on this computer only, and opens it in
# the web browser. A browser can't run the editor straight from the disk.
#
# Usage: python3 serve.py [PORT]     (default 8000, or the next free one)
#   Ctrl-C stops it. On Windows, double-clicking serve.py works too if
#   Python is installed.

import functools
import http.server
import os
import sys
import threading
import webbrowser

Here = os.path.dirname(os.path.abspath(__file__))
Site = next(d for d in (os.path.join(Here, "site"), Here)
	    if os.path.exists(os.path.join(d, "index.html")))


class Handler(http.server.SimpleHTTPRequestHandler):
	extensions_map = {**http.server.SimpleHTTPRequestHandler.extensions_map,
			  ".mjs": "text/javascript", ".js": "text/javascript",
			  ".wasm": "application/wasm", ".json": "application/json"}

	# the browser asks again for every file each time (unchanged ones come
	# back "not modified"), so after an update it never runs new modules
	# with old ones it kept
	def end_headers(self):
		self.send_header("Cache-Control", "no-cache")
		super().end_headers()

	def log_message(self, *args):
		pass


class Server(http.server.ThreadingHTTPServer):
	# (on Windows, reusing an address lets two servers have one port, and
	# the second would not move on to the next)
	allow_reuse_address = os.name != "nt"


def main():
	port = int(sys.argv[1]) if len(sys.argv) > 1 else 8000
	handler = functools.partial(Handler, directory=Site)
	for p in range(port, port + 20):
		try:
			server = Server(("127.0.0.1", p), handler)
			break
		except OSError:
			continue
	else:
		sys.exit(f"serve.py: no free port from {port}")
	url = f"http://localhost:{server.server_address[1]}/"
	print(f"The patch editor is at {url} (Ctrl-C stops it)", flush=True)
	threading.Timer(0.5, webbrowser.open, (url,)).start()
	try:
		server.serve_forever()
	except KeyboardInterrupt:
		pass


if __name__ == "__main__":
	main()
