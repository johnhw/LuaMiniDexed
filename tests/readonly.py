#!/usr/bin/env python3
#
# The test of boot.mode (tests/run-readonly.sh runs it: see there). Drives
# QEMU over its console, through the reboots: QEMU's reset leaves the RAM as it
# is, as a Pi's does, and a new QEMU is a power cut.
#
# readonly.py OUT       OUT: qemu/out, with sd.img (made by qemu/make-sd.sh)

import hashlib
import os
import re
import socket
import subprocess
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
OUT = sys.argv[1]
CARD = os.path.join(OUT, "sd.img")
SETTINGS = os.path.join(OUT, "minidexed.lua")
MONITOR = "/tmp/md-readonly-%d.sock" % os.getpid()
READY = "Lua main started"
failed = 0
logfile = open(os.path.join(OUT, "readonly.log"), "w")


def check(what, ok, more=""):
	global failed
	print(f"readonly: {what}: " + ("as expected" if ok else f"FAILED {more}"), flush=True)
	failed += not ok


def card():
	with open(CARD, "rb") as f:
		return hashlib.sha256(f.read()).hexdigest()


def settings(text):
	"""The card's minidexed.lua: the test card's, and text after it"""
	path = os.path.join(OUT, "readonly-minidexed.lua")
	with open(SETTINGS) as f, open(path, "w") as g:
		g.write(f.read() + text + "\n")
	subprocess.run(["mcopy", "-o", "-i", CARD, path, "::/minidexed.lua"], check=True)


class Pi:
	"""A QEMU, from power on to power off"""
	def __init__(self, *extra, options=()):
		self.lines = []
		self.at = 0
		self.p = subprocess.Popen(["timeout", "-k", "5", "400", os.path.join(REPO, "qemu", "run.sh"), "-L", "4",
					   "-m", MONITOR, *options, "--", *extra],
					  stdin=subprocess.PIPE, stdout=subprocess.PIPE,
					  stderr=subprocess.STDOUT, start_new_session=True)
		threading.Thread(target=self.read, daemon=True).start()

	def read(self):
		for line in self.p.stdout:
			line = line.decode("latin-1").rstrip("\r\n")
			logfile.write(line + "\n")
			logfile.flush()
			self.lines.append(line)

	def wait(self, pattern, seconds=60):
		"""The next line that matches, from the last found on; None: none came"""
		end = time.time() + seconds
		while time.time() < end:
			while self.at < len(self.lines):
				self.at += 1
				m = re.search(pattern, self.lines[self.at - 1])
				if m:
					return m
			time.sleep(0.05)
		return None

	def seen(self, pattern, seconds=60):
		"""A line that matches, at any time since power on (where the other searches went past it); None: none came"""
		end = time.time() + seconds
		while time.time() < end:
			for line in list(self.lines):
				m = re.search(pattern, line)
				if m:
					return m
			time.sleep(0.05)
		return None

	def type(self, line):
		self.p.stdin.write(line.encode() + b"\n")
		self.p.stdin.flush()

	def lua(self, code, seconds=20):
		"""What Lua code prints after "=> " (one line; not the console's echo)"""
		self.type("lua " + code)
		m = self.wait(r"lua: => (.*)$", seconds)
		return m.group(1) if m else None

	def state(self):
		return self.lua('local n = require("native") print("=> " .. require("card").mode() .. " " '
				'.. n.md_card_locked() .. " " .. n.test.md_card_writes())')

	def booted(self, seconds=90):
		ok = self.wait(READY, seconds) is not None
		self.type("")
		time.sleep(1.5)			# (its problems shown, its last steps)
		return ok

	def monitor(self, command):
		s = socket.socket(socket.AF_UNIX)
		s.connect(MONITOR)
		time.sleep(0.2)
		s.recv(4096)
		s.sendall(command.encode() + b"\n")
		time.sleep(0.5)
		reply = s.recv(4096).decode("latin-1")
		s.close()
		return reply

	def reset(self):
		"""A reset nobody asked for. Not while USB starts: QEMU then leaves its interrupt on, and
		one time in five the next boot hangs in it, before main()"""
		begun = max(i for i, x in enumerate(self.lines) if re.search(READY, x))
		end = time.time() + 20
		while time.time() < end and not any("net: " in x for x in self.lines[begun:]):
			time.sleep(0.1)
		time.sleep(0.5)
		self.monitor("system_reset")

	def off(self):
		"""The power cut"""
		os.killpg(self.p.pid, 9)
		self.p.wait()


# Each way of writing to the card there is: true if it was refused
ATTEMPTS = r'''
local card, lfs, native = require "card", require "lfs", require "native"
local datafile, record = require "datafile", require "record"
local ffi = require "ffi"
local M = {}
local function no(v, why) return not v and type(why) == "string" and why:find("read%-only") ~= nil end
M.list = {
  { "a new file", function() return no(io.open("SD:/new.txt", "w")) end },
  { "a file added to", function() return no(io.open("SD:/minidexed.lua", "a")) end },
  { "a file opened to change", function() return no(io.open("SD:/minidexed.lua", "r+b")) end },
  { "a path with no volume", function() return no(io.open("/new.txt", "wb")) end },
  { "os.remove", function() return no(os.remove("SD:/performance.lua")) end },
  { "os.rename", function() return no(os.rename("SD:/performance.lua", "SD:/x.lua")) end },
  { "lfs.mkdir", function() return no(lfs.mkdir("SD:/newdir")) end },
  { "lfs.rmdir", function() return no(lfs.rmdir("SD:/performance")) end },
  { "datafile.write", function() return no(datafile.write("SD:/minidexed.lua", "x")) end },
  { "a script stored", function() return no(require("scripts").store("x", "return 1")) end },
  { "a voice stored", function() return no(require("synth").store_voice(1, 1, 1)) end },
  -- below Lua: FatFs refuses (10: FR_WRITE_PROTECTED), whoever asks
  { "FatFs, a folder", function() return native.md_fs_mkdir("SD:/newdir") == -10 end },
  { "FatFs, a removal", function() return native.md_fs_unlink("SD:/performance.lua") == -10 end },
  { "still read", function() local f = io.open("SD:/minidexed.lua") local ok = f and #f:read("*a") > 100
                             if f then f:close() end return ok end },
}
function M.run()
  for _, a in ipairs(M.list) do
    local ok, v = pcall(a[2])
    if not (ok and v) then print("=> not refused: " .. a[1] .. " " .. tostring(v)) return end
  end
  print("=> all " .. #M.list .. " refused")
end
return M
'''


def put(name, text):
	path = os.path.join(OUT, "readonly-put")
	with open(path, "w") as f:
		f.write(text)
	subprocess.run(["mcopy", "-o", "-i", CARD, path, "::" + name], check=True)


def write_works(pi):
	return pi.lua('local f, e = io.open("SD:/written.txt", "wb") local ok = f and f:write("x") if f then f:close() end '
		      'print("=> " .. tostring(ok and true) .. " " .. tostring(e))')


def one_boot():
	"""boot.mode normal: a mode asked for, for one boot"""
	settings("")
	pi = Pi()
	check("normal: booted", pi.booted())
	check("normal: the card open", (pi.state() or "").startswith("normal 0 "), pi.state())
	check("normal: a file written", write_works(pi) == "true nil")

	pi.type("reboot readonly")
	check("reboot readonly: booted", pi.booted())
	before = card()
	# (it writes once, as it locks the card: this Pi's RAM was seen to be kept)
	state = pi.state()
	check("reboot readonly: locked", (state or "").startswith("readonly 1 "), state)
	check("every way refused", (pi.lua('require("tests.readonlyways").run()', 30) or "").endswith("refused"))
	# what is asked for by hand says so on the display
	pi.type('lua require("actions").run("save_log")')
	time.sleep(1)
	check("save_log: said", (pi.lua('print("=> " .. table.concat({ require("menu").message_text() }, "|"))') or "")
	      .startswith("Log|Not saved|read-only"))
	pi.type('lua require("performance").save_as(false, function(ok, why) print("=> " .. tostring(ok) .. " " .. tostring(why)) end)')
	m = pi.wait(r"lua: => (.*)$", 20)
	check("a performance's save: refused, and why", bool(m) and "read-only" in m.group(1), m and m.group(1))
	pi.type('lua require("config").set("record.seconds", 5) require("config").set("record.mode", "once")')
	pi.type('lua require("record").start()')
	time.sleep(1)
	check("a recording: kept, not saved, and why",
	      "read-only SD card: plug in a USB drive" in
	      (pi.lua('local ok, why = require("record").stop() print("=> " .. tostring(why))') or ""))
	check("a recording: still held", pi.lua('print("=> " .. require("record").status().state)') == "held")
	# the recorder's own writer, in C++
	check("C++'s writer refused", pi.lua('print("=> " .. tostring(require("native").md_record_save("SD:/x.wav", 0, "", "") ~= 0))')
	      == "true")
	check("nothing written", pi.state() == state, pi.state())
	check("the card as it was, every byte", card() == before)

	# a reset nobody asked for (the watchdog's, on a Pi): the mode was for one
	# boot; the boot that did not finish is counted, in RAM
	pi.reset()
	check("a reset: booted", pi.booted())
	check("a reset: normal again", (pi.state() or "").startswith("normal 0 "))
	check("a reset: counted", pi.lua('print("=> " .. require("native").test.md_test_boot_unfinished())') == "1")
	pi.off()


def configured():
	"""boot.mode readonly in the settings"""
	settings('boot = { mode = "readonly" }')
	pi = Pi()
	check("readonly set: one reboot first (is the RAM kept?)", pi.wait("one reboot first", 60) is not None)
	check("readonly set: booted", pi.booted())
	check("readonly set: locked", (pi.state() or "").startswith("readonly 1 "), pi.state())
	pi.off()

	subprocess.run(["mmd", "-i", CARD, "::/lua/scripts"], stderr=subprocess.DEVNULL)
	put("/lua/scripts/new.lua", "return {}")		# (it has no .bak: none is written, and nothing said)
	before = card()
	pi = Pi()
	check("the next power on: booted", pi.booted())
	said = pi.lua('print("=> " .. tostring(require("scripts").is_loaded("new")) .. " " .. tostring((require("menu").message_text())))')
	check("the next power on: nobody is told of a script's copy that was not written",
	      said is not None and said.startswith("true ") and "Not saved" not in said
	      and not any("not written" in x for x in pi.lines), said)
	check("the next power on: locked at once, nothing written", pi.state() == "readonly 1 0", pi.state())
	check("the next power on: no reboot first", not any("one reboot first" in x for x in pi.lines))
	pi.type("reboot")
	check("a plain reboot: booted", pi.booted())
	check("a plain reboot: locked", pi.state() == "readonly 1 0", pi.state())
	pi.type("reset")
	check("a full reset: booted", pi.booted())
	check("a full reset: locked", pi.state() == "readonly 1 0", pi.state())
	check("the card as it was, every byte", card() == before)

	# the ways back
	pi.type("reboot normal")
	check("reboot normal: booted", pi.booted())
	check("reboot normal: open", (pi.state() or "").startswith("normal 0 "), pi.state())
	check("reboot normal: a file written", write_works(pi) == "true nil")
	pi.type("reboot")
	check("the boot after it: booted", pi.booted())
	# (the open boot did not run its minute: if the card's record has more than that one cut,
	# it is cleared as the card is locked, one sector; the next boot writes nothing. A reboot
	# within 10 s of the start is a cut too, and how long a start takes here is the computer's)
	check("the boot after it: locked again", pi.state() in ("readonly 1 0", "readonly 1 1"), pi.state())
	pi.type("reboot")
	check("the one after that: booted", pi.booted())
	check("the one after that: nothing written", pi.state() == "readonly 1 0", pi.state())
	pi.type("raw ttyS1 F0 7D 4D 44 0A 00 F7")
	check("the SysEx: booted", pi.booted())
	check("the SysEx: open", (pi.state() or "").startswith("normal 0 "), pi.state())
	pi.type("reboot")
	pi.booted()
	pi.type('lua local a = require("actions") for _ = 1, 3 do a.run("home") end require("menu").go("/SD Card")')
	time.sleep(0.5)
	pi.type('lua require("menu").event("select")')		# (Unlock? No: nothing)
	time.sleep(1)
	check("the menu, No: still up", pi.state() in ("readonly 1 0", "readonly 1 1"), pi.state())
	pi.type('lua require("menu").event("up") require("menu").event("select")')
	check("the menu, Yes: booted", pi.booted())
	check("the menu, Yes: open", (pi.state() or "").startswith("normal 0 "), pi.state())
	pi.off()
	pi = Pi()
	check("a power cut: booted", pi.booted())
	check("a power cut: locked", pi.state() in ("readonly 1 0", "readonly 1 1"), pi.state())
	pi.off()
	subprocess.run(["mdeltree", "-i", CARD, "::/lua/scripts"], stderr=subprocess.DEVNULL)


def button():
	"""The reset button: held on, the way back (its pin driven low here)"""
	settings('boot = { mode = "readonly" }\nreset_button = { pin = 5, hold = 1000, unlock_hold = 4000 }')
	pi = Pi()
	pi.booted()
	time.sleep(2)				# (QEMU's pins are low: held from before the start is no reset asked for)
	check("the button held as it starts: nothing", (pi.state() or "").startswith("readonly 1 "))
	pi.type('lua require("native").md_gpio_write(5, 1)')
	time.sleep(0.2)
	pi.type('lua require("native").md_gpio_write(5, 0)')
	check("the button held 1 s: a safe reset", pi.wait("Full reset in safe mode", 20) is not None)
	check("the button held on: a reboot", pi.wait("Compile time", 30) is not None)
	check("the button held on: booted", pi.booted())
	check("the button held on: open", (pi.state() or "").startswith("normal 0 "), pi.state())
	pi.off()


def iron():
	settings('boot = { mode = "iron", usb_settle = 5 }\nnetwork.ftp = true')
	pi = Pi()				# (clears what the parts before left in the boot's record)
	pi.booted()
	pi.off()
	before = card()
	usb = os.path.join(OUT, "readonly-usb.img")
	subprocess.run(["mkfs.vfat", "-F", "32", "-C", usb, "65536"], check=True, stdout=subprocess.DEVNULL) \
		if not os.path.exists(usb) else None
	pi = Pi("-drive", f"file={usb},if=none,id=stick,format=raw", "-device", "usb-hub,id=hub,port=1",
		"-device", "usb-storage,drive=stick,id=st,port=1.1", "-device", "usb-kbd,id=kbd,port=1.2")
	check("iron: booted", pi.booted())
	check("iron: locked, nothing written", pi.state() == "iron 1 0", pi.state())
	off = pi.lua('local c = require("config").current print("=> " .. tostring(c.network.ftp) .. " " '
		     '.. tostring(c.lua.live_reload) .. " " .. tostring(c.lua.script_sysex))')
	check("iron: FTP, live reload and scripts by MIDI off", off == "false false false", off)
	time.sleep(6)
	usb_ok = pi.lua('local f, e = io.open("USB:/x.txt", "wb") local ok = f and f:write("x") if f then f:close() end '
			'print("=> " .. tostring(ok and true) .. " " .. tostring(e))')
	check("iron: a USB drive written", usb_ok == "true nil", usb_ok)
	# its files are in RAM soon: written there, and never on the card
	check("iron: the card let go", pi.seen("the SD card is let go", 60) is not None)	# (on a quick computer, before the USB drive's answer)
	check("iron: a file written in RAM", write_works(pi) == "true nil")
	kept = pi.lua('local f = io.open("SD:/written.txt", "rb") print("=> " .. tostring(f and f:read("*a"))) if f then f:close() end')
	check("iron: and read", kept == "x", kept)
	said = pi.lua('print("=> " .. tostring(require("sdram").sync()) .. " " .. tostring(select(2, require("sdram").sync())))')
	check("iron: a sync refused, and why", said == "nil read-only SD card (boot.mode iron)", said)
	keys = 'print("=> " .. require("native").md_device_present("ukbd1"))'
	check("iron: a keyboard there", pi.lua(keys) == "1")
	pi.monitor("device_del kbd")
	time.sleep(2)
	check("iron: unplugged", pi.lua(keys) == "0")
	# (one plugged in while running stalls QEMU itself: coming back, and a new
	# one ignored, are tried on a Pi: notes/testing.md)
	check("iron: still running", pi.state() == "iron 1 0", pi.state())
	check("iron: the card as it was, every byte", card() == before)
	pi.type("reboot normal")
	check("iron, reboot normal: booted", pi.booted())
	check("iron, reboot normal: open, FTP on again", pi.lua('print("=> " .. require("card").mode() .. " " '
	      '.. tostring(require("config").current.network.ftp))') == "normal true")
	pi.off()


def on_card(name):
	"""A file as the card has it, or None"""
	r = subprocess.run(["mtype", "-i", CARD, "::" + name], capture_output=True)
	return r.stdout.decode() if r.returncode == 0 else None


def sdram():
	"""boot.sdram in normal mode: the card let go, and a sync"""
	settings("boot.sdram = true")
	put_text = lambda text: ('local f = io.open("SD:/ram.txt", "wb") f:write("%s") f:close() print("=> " .. '
				 'require("sdram").status().unwritten)' % text)
	pi = Pi()
	check("in RAM: booted", pi.booted())
	check("in RAM: let go", pi.wait("the SD card is let go", 60) is not None)
	check("in RAM: open to write", pi.state().startswith("normal 0 "), pi.state())
	left = pi.lua(put_text("one"))
	check("in RAM: a file written, and not on the card", left is not None and int(left) > 0 and on_card("/ram.txt") is None, left)
	pi.reset()
	check("in RAM, a reset: booted", pi.booted())
	check("in RAM, a reset: counted", pi.lua('print("=> " .. require("native").test.md_test_boot_unfinished())') == "1")
	check("in RAM, a reset: what was not synced is lost",
	      pi.lua('print("=> " .. tostring(io.open("SD:/ram.txt", "rb")))') == "nil")
	check("in RAM: let go again", pi.wait("the SD card is let go", 60) is not None)
	pi.lua(put_text("two"))
	pi.type("sync")
	check("a sync", pi.wait("synced: all is on the SD card", 30) is not None)
	check("a sync: on the card", on_card("/ram.txt") == "two", on_card("/ram.txt"))
	check("a sync: the file system is whole", subprocess.run(["fsck.vfat", "-n", CARD], stdout=logfile).returncode == 0)
	put("/pc.txt", "from a PC")			# (as if the card had been in one)
	pi.lua(put_text("three"))
	before = card()
	pi.type("sync")
	check("the card changed meanwhile: refused", pi.wait("not the SD card that was loaded, or it was changed", 30) is not None)
	check("the card changed meanwhile: not a byte written", card() == before)
	pi.type("reboot")
	check("a reboot: what is lost is said", pi.wait("were not written to it", 20) is not None)
	check("a reboot: booted", pi.booted())
	check("a reboot: the file is the card's", pi.lua('print("=> " .. io.open("SD:/ram.txt", "rb"):read("*a"))') == "two")
	pi.off()
	for name in "/ram.txt", "/pc.txt":
		subprocess.run(["mdel", "-i", CARD, "::" + name], stderr=subprocess.DEVNULL)


class Keyboard:
	"""A USB MIDI keyboard (usbmididev.py) that a Pi is given: what is sent to it goes in"""
	def __init__(self):
		self.path = "/tmp/md-readonly-%d-midi.sock" % os.getpid()
		self.s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
		self.s.bind(("127.0.0.1", 0))
		self.s.settimeout(1)
		free = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
		free.bind(("127.0.0.1", 0))
		self.to = free.getsockname()
		free.close()
		self.p = subprocess.Popen([sys.executable, "-u", os.path.join(HERE, "usbmididev.py"), self.path, "bridge",
					   str(self.to[1])], stdout=logfile, stderr=logfile)
		end = time.time() + 10
		while not os.path.exists(self.path) and time.time() < end:
			time.sleep(0.05)
		self.qemu = ["-chardev", "socket,id=midi,path=" + self.path]

	def send(self, text):
		self.s.sendto(bytes.fromhex(text), self.to)

	def reboot(self, pi, what):
		"""The SysEx that opens the card, and that boot as far as its log goes: QEMU itself stops when
		the kernel sets its USB up again with a usb-redir device in a transfer"""
		self.send("F0 7D 4D 44 0A 00 F7")
		check(f"{what}, the reboot SysEx: open", pi.wait("The SD card can be written: asked for", 60) is not None)
		check(f"{what}, the reboot SysEx: the card's script runs again", pi.wait("scripts: loaded mine", 30) is not None)
		check(f"{what}, the reboot SysEx: booted", pi.wait(READY, 30) is not None)

	def heard(self):
		"""All that came back in a second or so"""
		got = b""
		try:
			while True:
				got += self.s.recv(4096)
		except socket.timeout:
			return got.hex().upper()

	def off(self):
		self.p.kill()
		self.p.wait()
		if os.path.exists(self.path):
			os.remove(self.path)


# Of the user's on the card, all of it run in a normal boot: a script, startup.lua, a module of
# MiniDexed's edited (one that the settings need), and a boot.cmd
MINE = ["/lua/scripts/mine.lua", "/lua/startup.lua", "/lua/util.lua", "/test/boot.cmd"]
RAN = ('print("=> " .. tostring(_G.MINE_SCRIPT) .. " " .. tostring(_G.MINE_STARTUP) .. " " '
       '.. tostring(require("util").Mine))')


def mine(there):
	if not there:
		for name in MINE:
			subprocess.run(["mdel", "-i", CARD, "::" + name], stderr=subprocess.DEVNULL)
		return
	for folder in "/lua/scripts", "/test":
		subprocess.run(["mmd", "-D", "s", "-i", CARD, "::" + folder], stderr=subprocess.DEVNULL)
	put(MINE[0], "_G.MINE_SCRIPT = true\n")
	put(MINE[1], "_G.MINE_STARTUP = true\n")
	with open(os.path.join(REPO, "src", "lua", "util.lua")) as f:
		text, last = f.read().rstrip().rsplit("\n", 1)
	assert last == "return M"
	put(MINE[2], text + "\nM.Mine = true\nreturn M\n")
	put(MINE[3], "echo MY-BOOT-CMD\n")


ALL_ON = """network.enabled, network.ftp, network.telnet, network.osc = true, true, true, true
network.type = "ethernet"
screen.enabled, record.mode = true, "once"
display.type = "ssd1306"
controls.buttons = { { pin = 5, click = "home" } }
midi.thru = { { from = "umidi1", to = "umidi1" } }
"""


def lockdown():
	mine(True)
	settings(ALL_ON)
	pi = Pi()				# (clears what the parts before left in the boot's record)
	check("before a lockdown: booted", pi.booted())
	check("before a lockdown: what is on the card runs", pi.lua(RAN) == "true true true")
	pi.off()
	settings('boot = { mode = "lockdown", usb_settle = 5 }\n' + ALL_ON)
	pi = Pi()
	pi.wait("one reboot first", 20)
	pi.booted()
	pi.off()
	before = card()
	usb = os.path.join(OUT, "readonly-usb.img")
	if not os.path.exists(usb):
		subprocess.run(["mkfs.vfat", "-F", "32", "-C", usb, "65536"], check=True, stdout=subprocess.DEVNULL)
	keys = Keyboard()
	pi = Pi("-drive", f"file={usb},if=none,id=stick,format=raw", "-device", "usb-hub,id=hub,port=1",
		"-device", "usb-storage,drive=stick,id=st,port=1.1", "-device", "usb-kbd,id=kbd,port=1.2",
		*keys.qemu, "-device", "usb-redir,chardev=midi,port=1.3")
	check("lockdown: booted", pi.booted())
	check("lockdown: locked, nothing written", pi.state() == "lockdown 1 0", pi.state())
	off = pi.lua('local c = require("config").current print("=> " .. table.concat({ tostring(c.network.enabled), '
		     'tostring(c.screen.enabled), tostring(c.sound.also_hdmi), c.record.mode, c.display.type, #c.controls.buttons, '
		     '(require("screen").size()) }, " "))')
	check("lockdown: no network, screen or recording; the display and the buttons",
	      off == "false false false off ssd1306 1 0", off)
	check("lockdown: nothing of the card's runs", pi.lua(RAN) == "nil nil nil")
	load = pi.lua('print("=> " .. tostring(select(2, require("scripts").load("x", "_G.X = 1"))))')
	check("lockdown: nor is a script loaded", load == "x: not loaded (boot.mode lockdown)", load)
	time.sleep(8)
	devices = pi.lua('local p = require("native").md_device_present '
			 'print("=> " .. p("umidi1") .. p("ukbd1") .. p("umsd1") .. p("USB:"))')
	check("lockdown: of a USB MIDI keyboard, a PC keyboard and a drive, the first", devices == "1000", devices)
	down = 'print("=> " .. select(2, require("synth").voice_count(1)))'
	for name, send in ("USB", keys.send), ("serial", lambda text: pi.type("raw ttyS1 " + text)):
		send("90 3C 64")
		time.sleep(0.5)
		check(f"lockdown: a note on, {name}", pi.lua(down) == "1")
		send("80 3C 00")
		time.sleep(0.5)
		check(f"lockdown: a note off, {name}", pi.lua(down) == "0")
		pi.type('lua _G.MARK, _G.WAS = 1, require("synth").master_volume()')
		send("F0 7F 7F 04 01 00 11 F7")		# (the master volume)
		send("F0 7D 4D 44 05 00 F7")		# (a full reset)
		send("F0 7D 4D 44 01 01 78 00 00 F7")	# (a script's upload)
		time.sleep(1.5)
		same = pi.lua('print("=> " .. tostring(_G.MARK == 1 and _G.WAS == require("synth").master_volume()))')
		check(f"lockdown: no SysEx, {name}", same == "true", same)
	keys.heard()
	keys.send("B0 4A 40")
	keys.send("F0 7E 7F 06 01 F7")
	heard = keys.heard()
	check("lockdown: MIDI thru, without the SysEx; nothing answers", heard == "B04A40", heard)
	pi.type('lua _G.N = 0 require("hooks").on("ui.event", function() _G.N = _G.N + 1 end)')
	press = lambda: (pi.type("raw ttyS1 B0 2F 7F"), time.sleep(0.5), pi.type("raw ttyS1 B0 2F 00"), time.sleep(1))
	press()						# (CC 47: the menus' up)
	check("lockdown: a CC works the menus", pi.lua('print("=> " .. _G.N)') == "1")
	pi.type('lua require("config").current.boot.has.menus = false')
	press()
	check("without menus: it does not", pi.lua('print("=> " .. _G.N)') == "1")
	pi.type("reset")
	check("lockdown, a full reset: booted", pi.booted())
	check("lockdown, a full reset: as it was", pi.state() == "lockdown 1 0" and pi.lua(RAN) == "nil nil nil")
	check("lockdown: the card as it was, every byte", card() == before)
	keys.reboot(pi, "lockdown")
	pi.off()
	keys.off()


def headless():
	"""Its console does not answer: what it does is seen in its log and its trace of the synth"""
	mine(True)
	settings('boot = { mode = "headless-lockdown", usb_settle = 5 }\n' + ALL_ON)
	pi = Pi()
	pi.wait("one reboot first", 20)
	pi.booted()
	pi.off()
	before = card()
	keys = Keyboard()
	pi = Pi(*keys.qemu, "-device", "usb-redir,chardev=midi", options=("-a", "trace=1"))
	check("headless: booted", pi.booted())
	check("headless: the USB MIDI keyboard", pi.wait("umidi1", 30) is not None)
	time.sleep(3)
	start = pi.at
	check("headless: the console says nothing", pi.lua('print("=> here")', 4) is None)
	pi.type("reboot normal")
	time.sleep(3)
	check("headless: nor does it do anything", not any("Compile time" in x for x in pi.lines[start:]))
	keys.send("90 3C 64")
	check("headless: a note on", pi.wait(r"synth keydown tg=1 note=60", 10) is not None)
	keys.send("80 3C 00")
	check("headless: a note off", pi.wait(r"synth keyup tg=1 note=60", 10) is not None)
	keys.heard()
	keys.send("F0 7E 7F 06 01 F7")
	keys.send("F0 7D 4D 44 05 00 F7")
	keys.send("B0 4A 40")
	heard = keys.heard()
	check("headless: MIDI thru, without SysEx", heard == "B04A40", heard)
	said = "\n".join(pi.lines)
	check("headless: without anything", re.search("boot.mode headless-lockdown: without card, .*, console", said) is not None)
	check("headless: nothing of the card's runs", "MY-BOOT-CMD" not in said and "scripts loaded" not in said)
	check("headless: no reset", len(re.findall(READY, said)) == 1)
	check("headless: no Lua errors", not re.search("(?i)lua error|attempt to|traceback", said))
	check("headless: the card as it was, every byte", card() == before)
	keys.reboot(pi, "headless")
	pi.off()
	keys.off()


def trial():
	"""A mode asked for for a minute: the way back that needs nobody"""
	mine(False)
	settings("")
	pi = Pi()
	pi.booted()
	pi.type("reboot headless-lockdown 1441")
	check("too many minutes: refused", pi.wait("is not 1 to 1440 minutes", 10) is not None)
	pi.type("reboot headless-lockdown 1")
	check("headless for a minute: booted", pi.wait(READY, 90) is not None)
	begun = time.time()
	check("headless for a minute: the console says nothing", pi.lua('print("=> here")', 4) is None)
	check("headless for a minute: over", pi.wait("headless-lockdown was asked for 1 min: a reboot", 100) is not None)
	print("readonly: (after %d s)" % (time.time() - begun))
	check("after it: booted", pi.booted())
	check("after it: normal", (pi.state() or "").startswith("normal 0 "), pi.state())
	time.sleep(2)
	pi.type("reboot")
	pi.booted()
	check("and the next one: normal, and stays", (pi.state() or "").startswith("normal 0 "))
	pi.off()


def no_ram():
	"""A Pi whose RAM does not live through a reset is never locked"""
	settings('boot = { mode = "readonly" }')
	for _ in range(2):			# (once more, as it may have been the power that went)
		pi = Pi()
		check("RAM lost: a reboot to see", pi.wait("one reboot first", 60) is not None)
		pi.off()			# (the power cut stands for RAM that was lost)
	pi = Pi()
	check("RAM lost: booted", pi.booted())
	check("RAM lost: the card stays open", (pi.state() or "").startswith("normal 0 "), pi.state())
	check("RAM lost: a problem says so", any("the card stays writable" in x for x in pi.lines))
	pi.type("reboot")			# (kept this time: a power cut it was)
	check("RAM kept after all: booted", pi.booted())
	check("RAM kept after all: locked", (pi.state() or "").startswith("readonly 1 "), pi.state())
	pi.off()


def blackbox():
	"""What a reset nobody asked for leaves of the boot before it (support/blackbox.h)"""
	settings("")
	log = "SD:/minidexed-crash.log"
	there = 'local f = io.open("%s", "rb") local t = f and f:read("*a") if f then f:close() end ' % log
	pi = Pi()
	check("black box: booted", pi.booted())
	check("nothing left by a power cut", pi.lua('print("=> " .. tostring(require("blackbox").last_end()))') == "nil")
	pi.type('lua require("blackbox").add(41, 42) print("BLACKBOX-" .. "MARK")')
	time.sleep(1)
	pi.reset()		# (as a hang ends: nothing is told)
	check("black box, a reset: booted", pi.booted())
	check("a reset: ended badly", pi.lua('print("=> " .. tostring(require("blackbox").last_end()))') == "badly")
	check("a reset: written", pi.wait("what came before the last boot's end: " + log, 10) is not None
	      or any("what came before the last boot's end" in x for x in pi.lines))
	check("a reset: the events, the log and the start-up performance in it", pi.lua(
		there + 'print("=> " .. tostring(t and t:find("a script\'s: 41, 42", 1, true) and t:find("BLACKBOX-MARK", 1, true) '
		'and t:find("performance: bank 1", 1, true) and t:find("not known: a hang", 1, true) and true))') == "true")
	pi.type("reboot")
	check("black box, a reboot: booted", pi.booted())
	check("a reboot: ended well", pi.lua('print("=> " .. tostring(require("blackbox").last_end()))') == "well")
	pi.type('lua require("blackbox").add(43, 44)')
	pi.type("reboot readonly")
	check("black box, readonly: booted", pi.booted())
	pi.type('lua require("blackbox").add(45, 46)')
	time.sleep(1)
	pi.reset()
	check("black box, reset again: booted", pi.booted())
	pi.type("blackbox last")
	check("the console shows it", pi.wait("a script's: 45, 46", 20) is not None)
	pi.type("reboot")
	pi.booted()
	check("the one before kept", pi.lua('print("=> " .. tostring(io.open("SD:/minidexed-crash-old.log", "rb") ~= nil))') == "true")
	pi.off()


def fresh():
	"""A card with no boot record: this Pi not seen yet"""
	subprocess.run(["mdel", "-i", CARD, "::/data/boot.dat"], stderr=subprocess.DEVNULL)


put("/lua/tests/readonlyways.lua", ATTEMPTS)
try:
	for test in one_boot, fresh, configured, button, sdram, iron, lockdown, headless, trial, fresh, no_ram, blackbox:
		if len(sys.argv) < 3 or test.__name__ in sys.argv[2:]:
			test()
finally:
	mine(False)
	subprocess.run(["mcopy", "-o", "-i", CARD, SETTINGS, "::/minidexed.lua"])
	if os.path.exists(MONITOR):
		os.remove(MONITOR)
sys.exit(1 if failed else 0)
