#!/usr/bin/env python3
#
# Badly behaved network clients against the Pi, one after another at random:
# FTP uploads and downloads cut off or left unread, passive ports asked for
# and not used, connections made and dropped at once, garbage to FTP and
# telnet, telnet clients that leave in mid-answer, noise to every UDP port
# (OSC, MIDI, mDNS, RTP-MIDI). It halted the kernel of 24 December 2026
# several times in two minutes (notes/bug-hunt.md).
#
# Then the console's clock must show that the Pi has not restarted, and FTP
# must log in. Its uploads (SD:/data/storm*.bin) are removed.
#
# Usage: MINIDEXED_IP=... tests/hw/netstorm.py [--no-telnet] [SECONDS [SEED]]
#        (default 90 s, seed 1; --no-telnet: the console is left to you)
#   needs network.ftp, network.telnet = true. The Pi must be on a kernel with
#   the boot guard: a halt restarts it, five in a row boot it without the
#   network (the reboot SysEx brings it back: notes/testing.md).
#   Exit status 0 if it did not restart and FTP answers.

import os
import random
import re
import socket
import struct
import sys
import time

IP = os.environ.get("MINIDEXED_IP") or sys.exit("netstorm.py: set MINIDEXED_IP")
args = [a for a in sys.argv[1:] if a != "--no-telnet"]
TELNET = "--no-telnet" not in sys.argv
SECONDS = float(args[0]) if args else 90
User = os.environ.get("MINIDEXED_FTP_USER", "admin")	# (as tools/deploy.py)
Password = os.environ.get("MINIDEXED_FTP_PASSWORD", "admin")
R = random.Random(int(args[1]) if len(args) > 1 else 1)
UDP_PORTS = [8000, 1999, 5353, 5004, 5005, 137, 7]


def leave(s):
	"""Closes a connection: half the time with a reset, as a killed client's"""
	if R.random() < 0.5:
		s.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
	s.close()


def noise(most, least=0):
	return bytes(R.randrange(256) for _ in range(R.randrange(least, most)))


def command(s, line):
	s.sendall(line.encode() + b"\r\n")
	return s.recv(4096).decode("latin1")


def ftp():
	s = socket.create_connection((IP, 21), 5)
	s.settimeout(6)
	s.recv(500)
	command(s, "USER " + User)
	reply = command(s, "PASS " + Password)
	if not reply.startswith("230"):
		raise OSError(reply)
	return s


def passive(s):
	command(s, "TYPE I")
	reply = re.search(r"\((\d+),(\d+),(\d+),(\d+),(\d+),(\d+)\)", command(s, "PASV"))
	if not reply:
		raise OSError("no PASV")
	return socket.create_connection((IP, int(reply[5]) * 256 + int(reply[6])), 4)


def upload():
	s = ftp()
	d = passive(s)
	command(s, "STOR /SD/data/storm%d.bin" % R.randrange(3))
	d.sendall(bytes(R.randrange(200000)))
	if R.random() < 0.6:
		leave(d)
		time.sleep(R.random() * 0.3)
	leave(s)


def download():
	s = ftp()
	d = passive(s)
	command(s, "RETR /SD/performance.lua")
	d.recv(R.randrange(1, 20000))
	leave(d)
	leave(s)


def unread():
	"""Asks for a big file and reads none of it"""
	s = ftp()
	d = passive(s)
	command(s, "RETR /SD/kernel8-rpi4.img")
	time.sleep(R.random() * 3)
	for c in R.sample([s, d], 2):
		leave(c)


def port_unused():
	s = ftp()
	command(s, "PASV")
	leave(s)


def garbage():
	s = socket.create_connection((IP, R.choice([21, 23 if TELNET else 21])), 5)
	s.sendall(noise(3000, 1) + b"\r\n")
	time.sleep(R.random() * 0.2)
	leave(s)


def connect_and_go():
	connections = []
	for _ in range(R.randrange(1, 8)):
		try:
			connections.append(socket.create_connection((IP, R.choice([21, 21, 23 if TELNET else 21, 9003])), 2))
		except OSError:
			pass
	for s in connections:
		leave(s)


def telnet():
	s = socket.create_connection((IP, 23), 5)
	s.sendall(b"help\r\nstats\r\nsynth dump\r\nset\r\n")
	time.sleep(R.random() * 0.5)
	leave(s)


def udp():
	u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	for _ in range(200):
		u.sendto(noise(1472), (IP, R.choice(UDP_PORTS)))


def osc():
	u = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	for _ in range(50):
		value = R.choice([1, 1e30, float("nan"), -5])
		u.sendto(b"/tg/1/volume\0\0\0\0,f\0\0" + struct.pack(">f", value), (IP, 8000))


def uptime():
	"""The console's clock, in seconds"""
	for _ in range(20):
		try:
			s = socket.create_connection((IP, 23), 5)
			s.settimeout(1)
			s.sendall(b"stats\r\n")
			text, end = b"", time.time() + 4
			while time.time() < end and b"main loop:" not in text:
				try:
					text += s.recv(4096)
				except socket.timeout:
					pass
			s.close()
			for line in text.decode("latin1").splitlines():
				if re.search(r"events:|audio:|main loop:", line):
					print("  " + line[:200])
			h, m, sec = re.findall(r"(\d+):(\d+):([\d.]+) lua: ", text.decode("latin1"))[-1]
			return int(h) * 3600 + int(m) * 60 + float(sec)
		except (OSError, IndexError):
			time.sleep(3)
	return None


before, start = uptime(), time.time()
if before is None:
	sys.exit("netstorm.py: no console at %s" % IP)
clients = [upload, download, unread, port_unused, garbage, connect_and_go, udp, osc] + ([telnet] if TELNET else [])
done, refused = {}, 0
while time.time() - start < SECONDS:
	client = R.choice(clients)
	try:
		client()
		done[client.__name__] = done.get(client.__name__, 0) + 1
	except OSError:			# (busy with one before it: as it should be)
		refused += 1
		time.sleep(0.2)
print("clients:", ", ".join("%s %d" % c for c in sorted(done.items())), "; %d refused" % refused)

time.sleep(3)
after = uptime()
up = after is not None and after > before + (time.time() - start) - 10
print("ok: it has not restarted" if up else "FAILED: it restarted, or its console is gone (%s s, %s s before)" % (after, before))
answers = False
for _ in range(25):
	try:
		s = ftp()
		for n in range(3):
			command(s, "DELE /SD/data/storm%d.bin" % n)
		s.close()
		answers = True
		break
	except OSError:
		time.sleep(3)
print("ok: FTP answers" if answers else "FAILED: FTP does not answer")
sys.exit(0 if up and answers else 1)
