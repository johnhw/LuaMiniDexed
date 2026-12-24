# The test of tools/deploy.py and tests/hw/*.sh (deploy-test.sh runs it): a
# fake of MiniDexed's FTP server, the card a dictionary.
#
# deploy-test.py WORK           the test
# deploy-test.py run PORT ...   deploy.py's main() on PORT, with short waits
#                               (the scripts' $DEPLOY)

import os
import socket
import subprocess
import sys
import threading

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
sys.dont_write_bytecode = True
sys.path.insert(0, os.path.join(REPO, "tools"))
import deploy			# noqa: E402

if sys.argv[1] == "run":
	deploy.BusyWait = 0.01
	sys.argv = ["deploy.py", "--ip", "127.0.0.1", "--port", sys.argv[2]] + sys.argv[3:]
	try:
		deploy.main()
	except deploy.ftplib.all_errors as e:
		sys.exit(f"deploy: {e}")
	sys.exit(0)

Work = sys.argv[1]
failed = 0


def check(what, ok):
	global failed
	print(("ok: " if ok else "FAILED: ") + what)
	failed += not ok


class Server:
	def __init__(self):
		self.card = {}		# path from the card's root -> bytes
		self.busy = 0		# this many connections more are refused (421)
		self.broken = set()	# paths whose transfer breaks off
		self.reboots = 0
		self.mode = None	# the last SITE REBOOT's
		self.sock = socket.create_server(("127.0.0.1", 0))
		self.port = self.sock.getsockname()[1]
		threading.Thread(target=self.serve, daemon=True).start()

	def serve(self):
		while True:
			c, _ = self.sock.accept()
			with c:
				if self.busy:
					self.busy -= 1
					c.sendall(b"421 Maximum number of connections reached.\r\n")
					continue
				try:
					self.session(c)
				except OSError:
					pass

	def session(self, c):
		def say(text):
			c.sendall(text.encode() + b"\r\n")
		say("220 fake")
		data = None
		for line in c.makefile("r", encoding="latin-1", newline="\r\n"):
			cmd, _, arg = line.strip().partition(" ")
			path = arg.replace("/SD/", "", 1)
			if cmd == "USER":
				say("331 Password")
			elif cmd == "PASS":
				say("230 In")
			elif cmd == "TYPE":
				say("200 OK")
			elif cmd == "PASV":
				data = socket.create_server(("127.0.0.1", 0))
				p = data.getsockname()[1]
				say(f"227 Passive (127,0,0,1,{p >> 8},{p & 255})")
			elif cmd == "MKD":
				say("450 Directory creation failed.")
			elif cmd == "DELE":
				say("250 Deleted" if self.card.pop(path, None) is not None else "450 Not deleted")
			elif cmd == "RETR" and path not in self.card:
				say("450 Could not open file for reading.")
			elif cmd in ("RETR", "STOR"):
				say("150 OK")
				with data.accept()[0] as d:
					if path in self.broken:
						d.sendall(self.card[path][:3])
					elif cmd == "RETR":
						d.sendall(self.card[path])
					else:
						self.card[path] = d.makefile("rb").read()
				say("451 Aborted" if path in self.broken else "226 Complete")
			elif cmd == "BYE" or cmd == "SITE" and arg.upper().split()[:1] == ["REBOOT"]:
				self.mode = arg.upper()[7:]
				say("221 Goodbye. Rebooting")
				self.reboots += 1
				if self.card.get("lua/startup.lua", b"").find(b"loadtest") >= 0:
					self.card["loadtest.txt"] = b"done\n"	# (load.lua has run)
				return
			else:
				say("502 Command not implemented.")


S = Server()
Deploy = [sys.executable, os.path.abspath(__file__), "run", str(S.port)]


def run(*args):
	return subprocess.run(Deploy + list(args), capture_output=True, text=True, timeout=30)


def script(name, *args, out):
	"""A script of tests/hw against the fake; its exit status and text"""
	os.makedirs(out, exist_ok=True)
	env = dict(os.environ, DEPLOY=" ".join(Deploy), OUT=out, MINIDEXED_IP="127.0.0.1")
	r = subprocess.run(["bash", os.path.join(REPO, "tests", "hw", name)] + list(args),
			   capture_output=True, text=True, timeout=60, env=env)
	return r.returncode, r.stdout + r.stderr


def local(name, text=None):
	path = os.path.join(Work, name)
	if text is not None:
		with open(path, "w") as f:
			f.write(text)
	with open(path) as f:
		return f.read()


# get
S.card = {"a.lua": b"card's"}
f = os.path.join(Work, "a")
check("get: a file fetched", run("get", "a.lua", f).returncode == 0 and local("a") == "card's")
S.busy = 2
check("get: a busy server (421) tried again", run("get", "a.lua", f).returncode == 0)
local("a", "mine")
check("get: not on the card: 3", run("get", "b.lua", f).returncode == 3 and local("a") == "mine")
S.broken = {"a.lua"}
check("get: a transfer that fails: 1", run("get", "a.lua", f).returncode == 1)
check("get: ... and the local file as it was", local("a") == "mine")
S.broken = set()
S.busy = 99
check("get: a server busy for good: 1", run("get", "a.lua", f).returncode == 1)
S.busy = 0

# The scripts: a startup.lua that could not be fetched is left alone; else
# put back, or taken away if there was none
Own = {"minidexed.lua": b"engine = {\n  tone_generators = 32,\n}\n", "performance.lua": b"return {}\n", "lua/startup.lua": b"-- mine\n"}
for name in ("wavedemo.sh", "load.sh", "run-hw.sh"):
	S.card, S.broken = dict(Own), {"lua/startup.lua", "performance.lua"}
	status, text = script(name, out=os.path.join(Work, name))
	check(f"{name}: a file of the card's not fetched: it stops", status == 1 and "could not fetch" in text)
	check(f"{name}: ... with nothing on the card changed", S.card == Own)
	S.broken = set()

for card in (dict(Own), {k: v for k, v in Own.items() if k != "lua/startup.lua"}):
	had = "lua/startup.lua" in card and "own startup.lua" or "no startup.lua"
	out = os.path.join(Work, had.replace(" ", "-"))
	S.card = dict(card)
	S.busy = 2
	status, _ = script("wavedemo.sh", out=out)
	check(f"wavedemo.sh: on ({had})", status == 0 and b"WAVEDEMO_NOTE" in S.card["lua/startup.lua"])
	status, _ = script("wavedemo.sh", "remove", out=out)
	check(f"wavedemo.sh: the card as it was ({had})", status == 0 and S.card == card)
	S.busy = 2
	status, text = script("load.sh", "8", "16", out=out)
	check(f"load.sh: run ({had})", status == 0 and "PASSED" in text)
	check(f"load.sh: the card as it was ({had})", S.card == card)

# A run cut short left the test's settings: not taken for the card's own
out = os.path.join(Work, "own-startup.lua")
with open(os.path.join(out, "load-minidexed.lua"), "rb") as f:
	left = dict(Own, **{"minidexed.lua": f.read()})
for name in ("load.sh", "run-hw.sh"):
	S.card = dict(left)
	status, text = script(name, out=out)
	check(f"{name}: a test's settings on the card refused", status == 1 and "cut short" in text and S.card == left)
	with open(os.path.join(out, "card-minidexed.lua"), "rb") as f:
		check(f"{name}: ... the card's own copy kept", f.read() == Own["minidexed.lua"])

# The next boot's mode (boot.mode, for that boot only)
run("reboot")
check("reboot: no mode", S.mode == "")
run("reboot", "normal")
check("reboot normal: the mode asked for", S.mode == "NORMAL")

print(f"deploy: {failed} failed")
sys.exit(1 if failed else 0)
