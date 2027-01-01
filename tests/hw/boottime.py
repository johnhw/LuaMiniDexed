#!/usr/bin/env python3
#
# The boot of a real Pi, timed from outside: from the reset itself, of which
# the Pi knows nothing (its clock starts seconds later, after the boot ROM and
# the EEPROM's bootloader), to the start-up performance playing.
#
# This PC listens to the Pi's serial MIDI output (GPIO14) through a USB serial
# adapter on a Windows COM port, from WSL. The line drops as the Pi resets,
# which reads as a 0 byte: the start. SD:/lua/startup.lua, put there for the
# test, then sends the Pi's own clock, twice.
#
# Usage: MINIDEXED_IP=IP tests/hw/boottime.py [-p COM3] [-t] [NAME [N]]
#   N reboots (default 8), and their medians; NAME is for the printout
#   -t  boots by the firmware's tryboot (SD:/tryboot.txt in place of
#       config.txt, for that boot): other firmware on trial, with its
#       start_file, fixup_file and device_tree lines
#
# Needs network.ftp and network.telnet on the card, serial MIDI on (no
# logdev=ttyS1 in cmdline.txt), and no SD:/lua/startup.lua of its own (it is
# removed after).

import argparse
import os
import re
import socket
import statistics
import subprocess
import sys
import tempfile
import threading
import time

Deploy = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "tools", "deploy.py")

# Each byte received: its time (ms) and value, a line each
Listen = r"""
$ErrorActionPreference = 'Stop'
$p = New-Object System.IO.Ports.SerialPort '%PORT%',31250,'None',8,'One'
$p.DtrEnable = $true; $p.RtsEnable = $true; $p.ReadTimeout = 500; $p.Open()
$w = [Diagnostics.Stopwatch]::StartNew()
[Console]::Out.WriteLine('READY'); [Console]::Out.Flush()
while ($w.Elapsed.TotalSeconds -lt %SECS%) {
	try { $b = $p.ReadByte() } catch [TimeoutException] { continue }
	[Console]::Out.WriteLine(('{0:F2} {1:X2}' -f $w.Elapsed.TotalMilliseconds, $b)); [Console]::Out.Flush()
}
$p.Close()
"""

# F0 7D ID <the clock, us: 5 x 7 bits> F7: ID 62 from startup.lua, 63 when
# the start-up performance has been applied
Startup = r"""-- tests/hw/boottime.py's: safe to delete
local native, midi, hooks = require "native", require "midi", require "hooks"
local function mark(id)
  local t = tonumber(native.md_clock_us())
  local s = string.char(0xF0, 0x7D, id)
  for i = 4, 0, -1 do s = s .. string.char(math.floor(t / 128 ^ i) % 128) end
  midi.send("ttyS1", s .. "\247")
end
mark(0x62)
hooks.on("performance.applied", function() mark(0x63) end, { owner = false })
"""


def console(ip, command, wait=60):
	end = time.time() + wait
	while time.time() < end:
		try:
			with socket.create_connection((ip, 23), 3) as s:
				time.sleep(0.8)
				s.sendall(command.encode() + b"\r\n")
				time.sleep(0.3)
			return
		except OSError:
			time.sleep(1)
	sys.exit("boottime: no console (network.telnet)")


def marks(rx):
	"""{ ID: (when received, the Pi's clock) }, ms"""
	found = {}
	for i in range(len(rx) - 8):
		if rx[i][1] == 0xF0 and rx[i + 1][1] == 0x7D and rx[i + 2][1] in (0x62, 0x63):
			us = 0
			for j in range(3, 8):
				us = us * 128 + rx[i + j][1]
			found[rx[i + 2][1]] = (rx[i][0], us / 1000)
	return found


def main():
	a = argparse.ArgumentParser(description="A Pi's boot, timed from outside")
	a.add_argument("-p", "--port", default="COM3")
	a.add_argument("-t", "--tryboot", action="store_true")
	a.add_argument("name", nargs="?", default="boot")
	a.add_argument("n", nargs="?", type=int, default=8)
	a = a.parse_args()
	ip = os.environ.get("MINIDEXED_IP") or sys.exit("boottime: MINIDEXED_IP is not set")

	with tempfile.TemporaryDirectory() as tmp:
		startup, listen = os.path.join(tmp, "startup.lua"), os.path.join(tmp, "listen.ps1")
		with open(startup, "w") as f:
			f.write(Startup)
		with open(listen, "w") as f:
			f.write(Listen.replace("%PORT%", a.port).replace("%SECS%", str(a.n * 70 + 60)))
		got = subprocess.run([Deploy, "get", "lua/startup.lua", os.path.join(tmp, "own")], stdout=subprocess.DEVNULL).returncode
		if got == 0:
			sys.exit("boottime: the card has a SD:/lua/startup.lua: move it first")
		if got != 3:	# (3: the card has none. Any other, and it may have: it would be written over, then deleted)
			sys.exit("boottime: could not see whether the card has a SD:/lua/startup.lua: stopped, the card as it was")
		subprocess.run([Deploy, "put", startup, "lua/startup.lua"], check=True, stdout=subprocess.DEVNULL)
		path = subprocess.run(["wslpath", "-w", listen], capture_output=True, text=True).stdout.strip()
		p = subprocess.Popen(["powershell.exe", "-NoProfile", "-ExecutionPolicy", "Bypass", "-File", path],
				     stdout=subprocess.PIPE, stdin=subprocess.DEVNULL, text=True)
		try:
			measure(a, ip, p)
		finally:
			p.kill()
			subprocess.run([Deploy, "rm", "lua/startup.lua"], stdout=subprocess.DEVNULL)


def measure(a, ip, p):
	rx = []

	def read():
		for line in p.stdout:
			m = re.match(r"([\d.]+) ([0-9A-F]{2})$", line.strip())
			if m:
				rx.append((float(m.group(1)), int(m.group(2), 16)))
			elif line.strip() != "READY":
				print("boottime:", line.strip())
	threading.Thread(target=read, daemon=True).start()
	time.sleep(3)

	results = []
	for k in range(a.n):
		rx.clear()
		console(ip, 'lua require("native").' + ("md_tryboot()" if a.tryboot else "md_reboot()"))
		found, end = {}, time.time() + 40
		while time.time() < end and len(found) < 2:
			time.sleep(0.2)
			found = marks(list(rx))
		drops = [t for t, b in rx if b == 0 and 0x62 in found and t < found[0x62][0] - 300]
		if len(found) < 2 or not drops:
			print(f"{a.name} {k}: not seen whole")
			continue
		before = found[0x62][0] - found[0x62][1] - drops[0]
		clock = found[0x63][1]
		results.append((before, clock, before + clock))
		print(f"{a.name} {k}: {before:.0f} ms to the Pi's clock, {clock:.0f} on it to the performance: "
		      f"{before + clock:.0f}", flush=True)
		time.sleep(14)			# (the network up, the boot's writes done)
	if not results:
		sys.exit("boottime: nothing measured")
	for i, what in enumerate(("reset to the Pi's clock", "the Pi's clock at the performance", "in all")):
		v = [r[i] for r in results]
		print(f"{a.name}: {what}: median {statistics.median(v):.0f} ms ({min(v):.0f} to {max(v):.0f}, n = {len(v)})")


main()
