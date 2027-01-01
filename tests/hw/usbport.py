#!/usr/bin/env python3
#
# Switches the power of a USB port of the Pi 4 (its own hub's: 1-4), as if
# what is plugged in were pulled out and put back, with nobody at the Pi. From
# Lua over telnet: the hub's control requests, called at their addresses in
# the kernel's ELF file (which must be the kernel that runs).
#
# Usage: MINIDEXED_IP=... tests/hw/usbport.py [-e ELF] STEP...
#   STEP  offN, onN   port N's power
#         list        each port's result and status (0103: a device, set up)
#         S           wait S seconds
#   e.g. tests/hw/usbport.py list off3 4 on3 5 list off3 on3 5 list
#   -e    default: this clone's src/kernel8-rpi4.elf
# It stops if the Pi runs another build than the ELF file is of: a call at
# another build's address crashes the Pi.
# What the console logs meanwhile is printed.

import glob
import os
import re
import socket
import subprocess
import sys
import time

REPO = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.join(REPO, "tools"))
import deploy				# noqa: E402

args = sys.argv[1:]
elf = os.path.join(REPO, "src", "kernel8-rpi4.elf")
if args[:1] == ["-e"]:
	elf, args = args[1], args[2:]
ip = os.environ.get("MINIDEXED_IP")
if not ip or not args:
	sys.exit("usbport.py: set MINIDEXED_IP, and give the steps (see its top)")

if not os.path.exists(elf):
	sys.exit("usbport.py: no %s: build it, or -e ELF" % elf)
built, runs = deploy.image_build(elf), deploy.running(ip)
if not runs:
	sys.exit("usbport.py: the Pi's console does not answer (network.telnet)")
if not built or deploy.build_name(*built) != runs[0]:
	sys.exit("usbport.py: the Pi runs %s, and %s is %s" % (runs[0], elf, built and deploy.build_name(*built) or "of no build it says"))

toolchains = os.environ.get("TOOLCHAIN_DIR", os.path.expanduser("~/toolchains"))
nm = (glob.glob(toolchains + "/*/bin/aarch64-none-elf-nm") + ["aarch64-none-elf-nm"])[0]
symbols = subprocess.run([nm, "-C", elf], capture_output=True, text=True, check=True).stdout.splitlines()


def address(name):
	found = [line.split()[0] for line in symbols if line.endswith(" T " + name)]
	if len(found) != 1:
		sys.exit("usbport.py: %s: %d in %s" % (name, len(found), elf))
	return "0x" + found[0].lstrip("0")


HUB = ('lua local f = require("ffi") local c = f.cast '
       'local hub = c("void *(*) (void *, const char *, bool)", %s) (c("void *(*) (void)", %s) (), "uhub1", false) '
       'local host = c("void *(*) (void *)", %s) (hub) local ep = c("void *(*) (void *)", %s) (hub) '
       'local request = c("int (*) (void *, void *, uint8_t, uint8_t, uint16_t, uint16_t, void *, uint16_t)", %s) '
       % tuple(address(n) for n in (
	"CDeviceNameService::GetDevice(char const*, bool)", "CDeviceNameService::Get()",
	"CUSBFunction::GetHost() const", "CUSBFunction::GetEndpoint0() const",
	"CUSBHostController::ControlMessage(CUSBEndpoint*, unsigned char, unsigned char, unsigned short, "
	"unsigned short, void*, unsigned short)")))
LIST = HUB + ('local b, r = f.new("uint8_t[4] __attribute__((aligned(64)))"), {} for p = 1, 4 do '
	      'local n = request(host, ep, 0xA3, 0, 0, p, b, 4) r[p] = n .. ":" .. bit.tohex(b[0] + b[1] * 256, 4) end '
	      'return "ports", table.concat(r, " ")')
PORT_POWER = 8

s = socket.create_connection((ip, 23), 5)
s.settimeout(0.3)


def show(seconds):
	text, end = b"", time.time() + seconds
	while time.time() < end:
		try:
			text += s.recv(4096)
		except socket.timeout:
			pass
	for line in text.decode("latin1").splitlines():
		if re.match(r"\d\d:\d\d:", line) and "lua: > " not in line:
			print(line[:160])


show(0.6)
for step in args:
	m = re.match(r"(on|off)([1-4])$", step)
	if m:			# SET_FEATURE (3) or CLEAR_FEATURE (1), to a port
		s.sendall((HUB + "return '%s', request(host, ep, 0x23, %d, %d, %s, nil, 0)\r\n"
			   % (step, 3 if m[1] == "on" else 1, PORT_POWER, m[2])).encode())
		show(0.8)
	elif step == "list":
		s.sendall(LIST.encode() + b"\r\n")
		show(1)
	else:
		show(float(step))
