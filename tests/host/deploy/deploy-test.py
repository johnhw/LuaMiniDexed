# The test of tools/deploy.py and tests/hw/*.sh (deploy-test.sh runs it): a
# fake of MiniDexed's FTP server, the card a dictionary; and a Pi that boots the
# kernels on it and answers on the console, for deploy.py's try.
#
# deploy-test.py WORK           the test
# deploy-test.py run PORT ...   deploy.py's main() on PORT, with short waits
#                               (the scripts' $DEPLOY)

import contextlib
import hashlib
import io
import os
import re
import shutil
import socket
import subprocess
import sys
import threading
import time
import types
import zlib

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
		self.stuck = {}		# path -> this many times more it is not deleted
		self.cut = {}		# path -> this many copies of it more are not whole
		self.ram = None		# the card is in RAM: what the card itself has; "locked": and is read-only
		self.on_reboot = lambda: None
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
		data, here = None, "/SD"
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
			elif cmd == "PWD":
				say(f'257 "{here}"')
			elif cmd == "CWD":
				here = arg.rstrip("/")
				say("250 OK")
			elif cmd == "LIST":		# (the working folder: files as "12-26-26  10:00AM  123 a.lua")
				say("150 OK")
				with data.accept()[0] as d:
					folder = (here + "/").replace("/SD/", "", 1)
					for f in self.card:
						if f.startswith(folder) and "/" not in f[len(folder):]:
							d.sendall(f"12-26-26  10:00AM  {len(self.card[f])} {f[len(folder):]}\r\n".encode())
				say("226 Complete")
			elif cmd == "MKD":
				say("450 Directory creation failed.")
			elif cmd == "DELE" and self.stuck.get(path):
				self.stuck[path] -= 1
				say("450 Not deleted")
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
						if self.cut.get(path):
							self.cut[path] -= 1
							self.card[path] = self.card[path][:7]
				say("451 Aborted" if path in self.broken else
				    "226 Complete, in RAM only: SITE SYNC" if cmd == "STOR" and self.ram is not None else "226 Complete")
			elif line.strip() == "SITE SYNC" and self.ram is not None:
				if "locked" in self.ram:
					say("550 Not synced: the SD card is read-only (boot.mode).")
				else:
					self.ram = dict(self.card)
					say("200 Synced: 1 KB written to the card.")
			elif cmd == "BYE" or cmd == "SITE" and arg.upper().split()[:1] == ["REBOOT"]:
				self.mode = arg.upper()[7:]
				self.reboots += 1
				self.on_reboot()	# (before the answer: the made-up clock goes on after it)
				say("221 Goodbye. Rebooting")
				if self.card.get("lua/startup.lua", b"").find(b"loadtest") >= 0:
					self.card["loadtest.txt"] = b"done\n"	# (load.lua has run)
				return
			else:
				say("502 Command not implemented.")


S = Server()
Deploy = [sys.executable, os.path.abspath(__file__), "run", str(S.port)]


def run(*args):
	return subprocess.run(Deploy + list(args), capture_output=True, text=True, timeout=30)


def script(name, *args, out, any_build=True):
	"""A script of tests/hw against the fake; its exit status and text. (any_build: ANY_BUILD=1, the
	kernel's build not asked of the console, which is not there)"""
	os.makedirs(out, exist_ok=True)
	env = dict(os.environ, DEPLOY=" ".join(Deploy), OUT=out, MINIDEXED_IP="127.0.0.1", MINIDEXED_SERIAL="/nonexistent")
	env.pop("ANY_BUILD", None)	# (whoever runs the tests may have it set)
	if any_build:
		env["ANY_BUILD"] = "1"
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
	S.stuck = {} if "lua/startup.lua" in card else {"lua/startup.lua": 1}	# (left there, the test ran at every boot)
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

# run-hw.sh with no console (its test fails): the card is as it was, one with no performance.lua too
for card in (dict(Own), {k: v for k, v in Own.items() if k != "performance.lua"}):
	had = "its own performance.lua" if "performance.lua" in card else "none"
	S.card = dict(card)
	status, text = script("run-hw.sh", "eq", out=os.path.join(Work, "hw"))
	left = {k: v for k, v in S.card.items() if not k.startswith(("lua/tests/", "examples/", "lua/library/", "test/library/"))}
	check(f"run-hw.sh: the card's own back ({had})", status == 1 and "FAILED: eq" in text and left == card)
# ... a name that is no test's: nothing is touched
S.card = dict(Own)
status, text = script("run-hw.sh", "eq", "nosuch", out=os.path.join(Work, "hw"))
check("run-hw.sh: no such test: stops", status == 2 and 'no test "nosuch"' in text and S.card == Own)
# ... and asked which kernel runs, with no answer: it stops before it touches the card
S.card = dict(Own)
status, text = script("run-hw.sh", "eq", out=os.path.join(Work, "hw"), any_build=False)
check("run-hw.sh: no answer to which kernel runs: stops", status == 1 and "did not say which kernel" in text and S.card == Own)

# Its reader gone (| head): its work is done, and its status its own
tool, img = os.path.join(REPO, "tools", "deploy.py"), local("none.img", "") or os.path.join(Work, "none.img")
p = subprocess.Popen([sys.executable, tool, "build"] + [img] * 3, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
p.stdout.close()
said = p.stderr.read()
check("build into a closed pipe: status 1, as into an open one, and no noise", p.wait() == 1 and said == b"")
p = subprocess.Popen([sys.executable, tool, "--ip", "127.0.0.1", "--port", str(S.port), "get", "minidexed.lua", os.path.join(Work, "piped")],
		     stdout=subprocess.PIPE, stderr=subprocess.PIPE)
p.stdout.close()
said = p.stderr.read()
check("get into a closed pipe: 0, and the file is here", p.wait() == 0 and said == b"" and local("piped") == Own["minidexed.lua"].decode())

# The next boot's mode (boot.mode, for that boot only)
run("reboot")
check("reboot: no mode", S.mode == "")
run("reboot", "normal")
check("reboot normal: the mode asked for", S.mode == "NORMAL")



# ---- a kernel on trial (try): a Pi that boots what the card has


def kernel(build, stamp=b"", parts=None):
	"""A kernel image of build (parts: its synth cores; none: of before they were said): its buildinfo module, as src/lua/embed.py puts it there"""
	c = zlib.compressobj(9, zlib.DEFLATED, -15)
	said = "" if parts is None else f'  parts = "{parts}",\n'
	text = f'return {{\n  tag = "x",\n  describe = "{build}",\n{said}}}\n'.encode()
	return b"code buildinfo\0 not a module" + os.urandom(3000) + b"buildinfo\0" + c.compress(text) + c.flush() + stamp + b"\0" * 9


class Pi:
	"""Boots config.txt's kernel, or tryboot.txt's once; hangs: builds that hang (the watchdog's
	reset then boots config.txt's); deaf: this many reboots more are not taken"""
	def __init__(self, card, build, hangs=(), deaf=0):
		self.now, self.booted, self.build, self.hangs, self.deaf = 5000.0, 0.0, build, hangs, deaf
		S.card, S.reboots, S.cut, S.on_reboot = card, 0, {}, self.reboot

	def boot(self, config):
		name = re.search(r"(?m)^kernel=(\S+)", S.card[config].decode())[1]
		path = os.path.join(Work, "booted.img")
		with open(path, "wb") as f:
			f.write(S.card[name])
		found = deploy.image_build(path)
		return found and deploy.build_name(*found)

	def reboot(self, config="config.txt"):
		if self.deaf:
			self.deaf -= 1
			return
		if S.ram is not None:
			S.card = {k: v for k, v in S.ram.items() if k != "locked"}
		self.booted, self.build = self.now + 5, self.boot(config)
		if self.build in self.hangs or not self.build:
			self.booted += 20
			self.build = self.boot("config.txt")

	def console(self, ip, code, seconds=5):
		if "md_tryboot" in code:
			self.reboot("tryboot.txt")
			return ""
		if self.now < self.booted or self.build in self.hangs:
			return ""
		assert "BUILD=" in code, code
		describe, _, parts = self.build.partition(" (")
		return f"0:00:01.00 lua: > lua {code}\n0:00:01.00 lua: BUILD={describe} PARTS={parts.rstrip(')')} UP={int(self.now - self.booted)}\n"

	def sleep(self, s):
		self.now += s


def deploy_here(pi, *args):
	"""deploy.py's main() in this process, against pi; what it exits with (None: no error), and prints"""
	deploy.console_lua = pi.console
	deploy.time = types.SimpleNamespace(sleep=pi.sleep, time=lambda: pi.now, strftime=time.strftime)
	sys.argv = ["deploy.py", "--ip", "127.0.0.1", "--port", str(S.port)] + list(args)
	said = io.StringIO()
	with contextlib.redirect_stdout(said):
		try:
			deploy.main()
		except SystemExit as e:
			return str(e.code), said.getvalue()
	return None, said.getvalue()


def image(name, data):
	path = os.path.join(Work, name)
	with open(path, "wb") as f:
		f.write(data)
	return path


Old, New, Pad = kernel("old-1"), kernel("new-2"), kernel("pad-3")
Config = b"arm_64bit=1\nkernel=kernel8-rpi4.img\n"
New_img = image("kernel8-rpi4.img", New)


def tried(what, status, config=Config, img=New_img, installed=False, sent=True, cut=0, build="old-1", **pi):
	"""A trial: what it exits with (a regex; None: no error), and what is on the card after"""
	p = Pi({"config.txt": config, "kernel8-rpi4.img": Old, "kernel8-rpi4-pad.img": Pad}, build, **pi)
	S.cut = {"kernel8-rpi4.img": cut}
	got, text = deploy_here(p, "try", "--no-lua", img)
	check(f"try: {what}", got is None if status is None else got is not None and re.search(status, got) is not None)
	check("try: ... the card's kernel", (S.card["kernel8-rpi4.img"] == New) == installed)
	check("try: ... what was sent for the trial", ("kernel8-try.img" in S.card) == sent)
	return p, text


check("the build that an image is", deploy.image_build(New_img) == ("new-2", ""))
r = run("build", New_img, image("not.img", b"buildinfo\0 nothing"))
check("build: each image's, and one that does not say", r.returncode == 1 and r.stdout == f"{New_img}: new-2\n{Work}/not.img: does not say\n")
p, text = tried("one that comes up is installed", None, installed=True)
check("try: ... and started", p.build == "new-2" and S.reboots == 1 and "installed: new-2" in text)
check("try: ... by a tryboot.txt that is config.txt but for the name",
      S.card["tryboot.txt"] == Config.replace(b"kernel8-rpi4", b"kernel8-try") and S.card["config.txt"] == Config)
p, _ = tried("one that hangs: the old one runs, and stays", "trial failed: old-1 started.*as it was", hangs=("new-2",))
check("try: ... with no other reboot", p.build == "old-1" and S.reboots == 0)
tried("the reboot for the trial not taken: the old boot's answer is not the trial's", "no new boot answered; old-1 is running", deaf=1)
p, text = tried("a copy that is not whole is sent again", None, installed=True, cut=1)
check("try: ... before the reboot", "is not what was sent" in text and p.build == "new-2")
p, _ = tried("a copy that is never whole: said, with no reboot", "NOT whole.*Do not reboot", cut=99)
check("try: ... and the trial kernel runs on", S.reboots == 0 and p.build == "new-2")
p, text = tried("another synth core's kernel in config.txt: tried and installed, and config.txt's starts",
		"on the card, whole, but was not seen to start: pad-3 started", installed=True, config=Config.replace(b"rpi4", b"rpi4-pad"))
check("try: ... with a word", "choose the DX7" in text)
tried("a config.txt that names none: no trial", "names no kernel8-rpi4.img", config=b"arm_64bit=1\n", sent=False)
tried("an image that does not say its build: no trial", "does not say which build", img=image("kernel7.img", b"x" * 100), sent=False)
tried("the build that runs already: no trial", "already running", build="new-2", sent=False)
Cored = image("cored.img", kernel("new-2", parts="dexed pad"))
r = run("build", Cored)
check("build: its synth cores", r.stdout == f"{Cored}: new-2 (dexed pad)\n")
New = open(Cored, "rb").read()
p, text = tried("the same commit with other synth cores is another build", None, img=Cored, build="new-2 (dexed)", installed=True)
check("try: ... and installed", "installed: new-2 (dexed pad)" in text)
tried("and with the same ones it is not", "already running", img=Cored, build="new-2 (dexed pad)", sent=False)
New = open(New_img, "rb").read()


class Late(Pi):				# (the first reboot after the trial is not taken)
	def reboot(self, config="config.txt"):
		self.deaf = config == "config.txt" and S.reboots <= self.lost
		Pi.reboot(self, config)


for lost, status in ((1, None), (9, "new-2 is on the card, whole, but was not seen to start: new-2 is running")):
	p = Late({"config.txt": Config, "kernel8-rpi4.img": Old}, "old-1")
	p.lost = lost
	got, text = deploy_here(p, "try", "--no-lua", New_img)
	check(f"try: the last reboot not taken ({lost})", (got is None and "installed: new-2" in text) if status is None
	      else got is not None and status in got)
	check("try: ... asked for again", S.reboots == 2 and "it did not reboot" in text)

# ---- kernel

p = Pi({"config.txt": Config, "kernel8-rpi4.img": Old}, "old-1")
got, _ = deploy_here(p, "kernel", "--no-lua", image("new.img", New))
check("kernel: a file of another name: refused", got is not None and "no kernel's name" in got and "new.img" not in S.card and S.reboots == 0)
S.cut = {"kernel8-rpi4.img": 9}
got, _ = deploy_here(p, "kernel", "--no-lua", New_img)
check("kernel: a copy that is not whole: no reboot", got is not None and "NOT whole" in got and S.reboots == 0)
S.cut = {}
got, _ = deploy_here(p, "kernel", "--no-lua", New_img)
check("kernel: sent, and rebooted", got is None and S.card["kernel8-rpi4.img"] == New and S.reboots == 1)

# ---- a card in RAM (boot.sdram): a reboot forgets what was not synced

for args in ("try", "--no-lua", New_img), ("kernel", "--no-lua", New_img):
	p = Pi({"config.txt": Config, "kernel8-rpi4.img": Old}, "old-1")
	S.ram = dict(S.card)
	got, text = deploy_here(p, *args)
	check(f"{args[0]}, the card in RAM: installed, and started", got is None and p.build == "new-2" and "Synced" in text)
	p = Pi({"config.txt": Config, "kernel8-rpi4.img": Old}, "old-1")
	S.ram = dict(S.card, locked=True)
	got, text = deploy_here(p, *args)
	check(f"{args[0]}, in RAM and read-only: said, and no reboot", got is not None and "in RAM only, and is lost" in got and S.reboots == 0 and p.build == "old-1")
S.ram = {}
got, text = deploy_here(p, "put", New_img, "x.img")
check("put, the card in RAM: said", got is None and "deploy.py sync writes it" in text and S.ram == {})
got, text = deploy_here(p, "sync")
check("sync", got is None and "x.img" in S.ram)
S.ram = None
got, text = deploy_here(p, "sync")
check("sync, to a kernel that has none", got is None)

# ---- the card's Lua modules brought up to date with the kernel (lua-sync)

clone = os.path.join(Work, "clone")
os.makedirs(os.path.join(clone, "src", "lua", "menu"), exist_ok=True)
os.makedirs(os.path.join(clone, "sdcard"), exist_ok=True)
shutil.copy(os.path.join(REPO, "src", "lua", "embed.py"), os.path.join(clone, "src", "lua"))
Modules = {"a.lua": b"new a\n", "b.lua": b"new b\n", "c.lua": b"new c\n", "menu/d.lua": b"new d\n"}
for name, data in Modules.items():
	with open(os.path.join(clone, "src", "lua", name), "wb") as f:
		f.write(data)
stamp = deploy.build_modules(clone, os.path.join(Work, "sd")).encode()


def copy(data):
	return data + b"--@ as built: %08X\n" % deploy_fnv(data)


def deploy_fnv(data):
	h = 2166136261
	for b in data:
		h = ((h ^ b) * 16777619) & 0xFFFFFFFF
	return h


def sha(data):
	return hashlib.sha1(data).hexdigest()


def synced(img, *args, card=None):
	p = Pi({"config.txt": Config, "kernel8-rpi4.img": Old, "lua/a.lua": b"old a", "lua/b.lua": b"mine",
		"lua/menu/d.lua": b"old d", "lua/BUILD": b"00000000\n",
		"lua/MANIFEST": f"{sha(b'old a')}  a.lua\n{sha(b'old b')}  b.lua\n{sha(b'old d')}  menu/d.lua\n".encode()} if card is None else
	       {"config.txt": Config, "kernel8-rpi4.img": Old, **card}, "old-1")
	return p, *deploy_here(p, *args, "--clone", clone, img)


New_lua = image("kernel8-rpi4.img", kernel("new-2", stamp + b"\0"))
p, got, text = synced(New_lua, "try")
check("lua-sync: a trial's modules", got is None and "installed" in text)
check("lua-sync: those as a release had them are replaced", (S.card["lua/a.lua"], S.card["lua/menu/d.lua"]) == (copy(b"new a\n"), copy(b"new d\n")))
check("lua-sync: an edited one is kept, and said", S.card["lua/b.lua"] == b"mine" and "b.lua is edited" in text)
check("lua-sync: one that was not there is not there", "lua/c.lua" not in S.card)
check("lua-sync: BUILD and MANIFEST are the new ones", S.card["lua/BUILD"].strip() == stamp and sha(copy(b"new c\n")).encode() in S.card["lua/MANIFEST"])
saved = [os.path.join(top, f) for top, _, files in os.walk(os.path.join(clone, "sdcard")) for f in files]
check("lua-sync: the old ones are saved", sorted(os.path.basename(f) for f in saved) == ["a.lua", "d.lua"])
p, got, text = synced(New_lua, "try", card={"lua/a.lua": copy(b"old a\n"), "lua/b.lua": copy(b"old b\n").replace(b"old", b"my"), "lua/BUILD": b"0\n"})
check("lua-sync: copies that say themselves what they are", S.card["lua/a.lua"] == copy(b"new a\n") and S.card["lua/b.lua"].startswith(b"my b") and "b.lua is edited" in text)
p, got, text = synced(image("kernel8-rpi4.img", New), "try")
check("lua-sync: another clone's modules: nothing is sent", got == "1" and S.card["lua/a.lua"] == b"old a" and "kernel8-try.img" not in S.card)

print(f"deploy: {failed} failed")
sys.exit(1 if failed else 0)
