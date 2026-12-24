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
	def __init__(self, *extra):
		self.lines = []
		self.at = 0
		self.p = subprocess.Popen(["timeout", "-k", "5", "400", os.path.join(REPO, "qemu", "run.sh"), "-L", "4",
					   "-m", MONITOR, "--", *extra],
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
				'.. n.md_card_locked() .. " " .. n.md_card_writes())')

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
	pi.monitor("system_reset")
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

	before = card()
	pi = Pi()
	check("the next power on: booted", pi.booted())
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
	# (the open boot did not run its minute: what the card's record counted is
	# cleared as the card is locked, two sectors; the next boot writes nothing)
	check("the boot after it: locked again", pi.state() == "readonly 1 2", pi.state())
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
	check("the menu, No: still up", pi.state() == "readonly 1 2", pi.state())
	pi.type('lua require("menu").event("up") require("menu").event("select")')
	check("the menu, Yes: booted", pi.booted())
	check("the menu, Yes: open", (pi.state() or "").startswith("normal 0 "), pi.state())
	pi.off()
	pi = Pi()
	check("a power cut: booted", pi.booted())
	check("a power cut: locked", pi.state() == "readonly 1 2", pi.state())
	pi.off()


def button():
	"""The reset button: held on, the way back (its pin driven low here)"""
	settings('boot = { mode = "readonly" }\nreset_button = { pin = 5, hold = 1000, unlock_hold = 4000 }')
	pi = Pi()
	pi.booted()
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


def no_ram():
	"""A Pi whose RAM does not live through a reset is never locked"""
	settings('boot = { mode = "readonly" }')
	pi = Pi()
	pi.wait("one reboot first", 60)
	pi.off()				# (the power cut stands for RAM that was lost)
	pi = Pi()
	check("RAM lost: booted", pi.booted())
	check("RAM lost: the card stays open", (pi.state() or "").startswith("normal 0 "), pi.state())
	check("RAM lost: a problem says so", any("the card stays writable" in x for x in pi.lines))
	pi.type("reboot")			# (kept this time: a power cut it was)
	check("RAM kept after all: booted", pi.booted())
	check("RAM kept after all: locked", (pi.state() or "").startswith("readonly 1 "), pi.state())
	pi.off()


def fresh():
	"""A card with no boot record: this Pi not seen yet"""
	subprocess.run(["mdel", "-i", CARD, "::/data/boot.dat"], stderr=subprocess.DEVNULL)


put("/lua/tests/readonlyways.lua", ATTEMPTS)
try:
	for test in one_boot, fresh, configured, button, iron, fresh, no_ram:
		if len(sys.argv) < 3 or test.__name__ in sys.argv[2:]:
			test()
finally:
	subprocess.run(["mcopy", "-o", "-i", CARD, SETTINGS, "::/minidexed.lua"])
	if os.path.exists(MONITOR):
		os.remove(MONITOR)
sys.exit(1 if failed else 0)
