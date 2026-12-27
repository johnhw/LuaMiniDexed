#!/usr/bin/env python3
#
# A USB MIDI keyboard for QEMU, which has none: the far end of QEMU's
# usb-redir device (the usbredir protocol, over a unix socket). It answers the
# host's requests as a class-compliant device does, and does what its script
# says once it is configured, so that tests can plug it in, play it, let
# transfers fail and pull it out.
#
# Usage: tests/usbmididev.py SOCKET STEP...
#   and QEMU with  -chardev socket,id=midi,path=SOCKET -device usb-redir,chardev=midi
#   (qemu/run.sh -k SOCKET; tests/run-usbmidi.sh does both)
# Steps, in order:
#   wait MS            nothing for MS
#   until FILE TEXT    until FILE (QEMU's log) has TEXT, after the last until's,
#                      at most 2 minutes (_ in TEXT: a space)
#   midi HEX           4-byte USB MIDI event packets (e.g. 09903C64: a note on)
#   error KIND         the next IN transfer fails: stall, ioerror, babble or timeout
#   setup N KIND       once it is plugged in next, the Nth control request (from 1)
#                      fails, as above (a poor lead, a plug pushed in slowly)
#   out KIND           from now on, transfers to the device: ok, stall, ioerror, hang
#   unplug / plug      out, and in again (plug waits until it is configured)
#   replug             out and in again at once (a knock on the plug)
#   bridge PORT        from now on, what comes to this UDP port of 127.0.0.1 goes to
#                      the host, a message a datagram, and what the host sends
#                      goes back to where the last came from: MIDI both ways for a
#                      program (tools/lua-sysex.py --port udp:127.0.0.1:PORT:OTHER)
#
# The log goes to stdout; it ends when QEMU goes.

import socket
import struct
import sys
import time

HELLO, CONNECT, DISCONNECT, RESET, IFACES, EPS = 0, 1, 2, 3, 4, 5
SETCONF, GETCONF, CONFSTAT, SETALT, GETALT, ALTSTAT = 6, 7, 8, 9, 10, 11
CANCEL, CONTROL, BULK = 21, 100, 101
Status = {"ok": 0, "ioerror": 3, "stall": 4, "timeout": 5, "babble": 6}

VENDOR, PRODUCT = 0x1209, 0x4D44
Device = struct.pack("<BBHBBBBHHHBBBB", 18, 1, 0x0110, 0, 0, 0, 64, VENDOR, PRODUCT, 0x0100, 1, 2, 0, 1)
Interfaces = (
	# audio control, with its header
	bytes([9, 4, 0, 0, 0, 1, 1, 0, 0]) + bytes([9, 0x24, 1, 0, 1, 9, 0, 1, 1]) +
	# MIDI streaming: its header, an embedded and an external jack each way
	bytes([9, 4, 1, 0, 2, 1, 3, 0, 0]) + bytes([7, 0x24, 1, 0, 1, 0x41, 0]) +
	bytes([6, 0x24, 2, 1, 1, 0]) + bytes([6, 0x24, 2, 2, 2, 0]) +
	bytes([9, 0x24, 3, 1, 3, 1, 2, 1, 0]) + bytes([9, 0x24, 3, 2, 4, 1, 1, 1, 0]) +
	bytes([9, 5, 0x01, 2, 64, 0, 0, 0, 0]) + bytes([5, 0x25, 1, 1, 1]) +
	bytes([9, 5, 0x81, 2, 64, 0, 0, 0, 0]) + bytes([5, 0x25, 1, 1, 3]))
Config = struct.pack("<BBHBBBBB", 9, 2, 9 + len(Interfaces), 2, 1, 0, 0x80, 50) + Interfaces
Strings = ["", "MiniDexed tests", "USB MIDI keyboard"]


class Gone(Exception):
	pass


# A message (SysEx, or a channel message) as USB MIDI event packets, and the bytes of such packets
def packets(message):
	if message[0] < 0xF0:
		return bytes([message[0] >> 4]) + message.ljust(3, b"\0")
	out = b""
	for i in range(0, len(message), 3):
		part = message[i:i + 3]
		out += bytes([4 if i + 3 < len(message) else 4 + len(part)]) + part.ljust(3, b"\0")
	return out


def plain(data):
	count = {4: 3, 5: 1, 6: 2, 7: 3, 15: 1}
	return b"".join(data[i + 1:i + 1 + count.get(data[i] & 15, 3)] for i in range(0, len(data) - 3, 4) if data[i])


class Keyboard:
	def __init__(self, server):
		self.s = server.accept()[0]
		self.buf = b""
		self.waiting = []		# IN transfers the host waits on: their ids
		self.queue = []			# data (bytes) or a status (int) for them
		self.out = 0			# the status of OUT transfers; None: never answered
		self.hung = {}			# OUT transfers never answered: their endpoints
		self.fails = {}			# control requests to come that fail: number, status
		self.controls = 0		# since it was plugged in
		self.configured = False
		self.heard = None		# called with what the host sends (bridge)
		self.send(HELLO, 0, b"tests/usbmididev.py".ljust(64, b"\0") + struct.pack("<I", 0))

	def send(self, kind, ident, data):
		self.s.sendall(struct.pack("<III", kind, len(data), ident) + data)

	def plug(self):
		self.controls = 0
		self.send(IFACES, 0, struct.pack("<I", 2) + bytes([0, 1]).ljust(32, b"\0") + bytes([1, 1]).ljust(32, b"\0")
			  + bytes([1, 3]).ljust(32, b"\0") + bytes(32))
		types, ifaces = bytearray([255] * 32), bytearray(32)
		types[0] = types[16] = 0
		types[1] = types[17] = 2
		ifaces[1] = ifaces[17] = 1
		self.send(EPS, 0, bytes(types) + bytes(32) + bytes(ifaces))
		self.send(CONNECT, 0, struct.pack("<BBBBHH", 1, 0, 0, 0, VENDOR, PRODUCT))
		print("plugged in", flush=True)

	# A transfer to a device that has gone fails. (QEMU does not do that for the
	# one its Pi's controller waits on: it kept the channel, one of 8, for good)
	def unplug(self):
		for ident in self.waiting:
			self.bulk(ident, 0x81, Status["babble"])
		self.send(DISCONNECT, 0, b"")
		self.waiting, self.queue, self.configured = [], [], False
		print("unplugged", flush=True)

	def bulk(self, ident, endpoint, status, data=b"", length=None):
		self.send(BULK, ident, struct.pack("<BBHI", endpoint, status, len(data) if length is None else length, 0) + data)

	def feed(self):
		while self.waiting and self.queue:
			what = self.queue.pop(0)
			if isinstance(what, int):
				self.bulk(self.waiting.pop(0), 0x81, what)
			else:
				self.bulk(self.waiting.pop(0), 0x81, 0, what)

	def control(self, ident, data):
		ep, request, rtype, _, value, index, length = struct.unpack("<BBBBHHH", data[:10])
		reply, status = b"", 0
		if rtype & 0x80:
			kind, n = value >> 8, value & 255
			if request == 6 and kind == 1:
				reply = Device
			elif request == 6 and kind == 2:
				reply = Config
			elif request == 6 and kind == 3 and n < len(Strings):
				text = Strings[n].encode("utf-16-le") if n else b"\x09\x04"
				reply = bytes([len(text) + 2, 3]) + text
			elif request == 0:
				reply = b"\0\0"
			else:
				status = 4
			reply = reply[:length]
			length = len(reply)
		self.controls += 1
		if self.controls in self.fails:
			status, reply, length = self.fails.pop(self.controls), b"", 0
			print("control request", self.controls, "fails", flush=True)
		self.send(CONTROL, ident, struct.pack("<BBBBHHH", ep, request, rtype, status, value, index, length) + reply)

	def packet(self, kind, ident, data):
		if kind == SETCONF:
			self.send(CONFSTAT, ident, bytes([0, data[0]]))
			self.configured = True
			print("configured", flush=True)
		elif kind == GETCONF:
			self.send(CONFSTAT, ident, bytes([0, 1]))
		elif kind == SETALT:
			self.send(ALTSTAT, ident, bytes([0, data[0], data[1]]))
		elif kind == GETALT:
			self.send(ALTSTAT, ident, bytes([0, data[0], 0]))
		elif kind == CONTROL:
			self.control(ident, data)
		elif kind == BULK:
			ep, _, length, _ = struct.unpack("<BBHI", data[:8])
			if ep & 0x80:
				self.waiting.append(ident)
			else:
				if self.heard:
					self.heard(data[8:])
				else:
					print("out", data[8:].hex(), flush=True)
				if self.out is None:
					self.hung[ident] = ep
				else:
					self.bulk(ident, ep, self.out, length=length if self.out == 0 else 0)
		elif kind == CANCEL:
			if ident in self.waiting:
				self.waiting.remove(ident)
			self.bulk(ident, self.hung.pop(ident, 0x81), 1)

	# The host's requests, for this long, or until done ()
	def run(self, seconds, done=lambda: False):
		end = time.monotonic() + seconds
		while not done():
			self.feed()
			left = end - time.monotonic()
			if left <= 0:
				return
			self.s.settimeout(left)
			try:
				got = self.s.recv(65536)
			except socket.timeout:
				return
			if not got:
				print("QEMU has gone", flush=True)
				raise Gone()
			self.buf += got
			while len(self.buf) >= 12:
				kind, length, ident = struct.unpack("<III", self.buf[:12])
				if len(self.buf) < 12 + length:
					break
				data, self.buf = self.buf[12:12 + length], self.buf[12 + length:]
				self.packet(kind, ident, data)


def bridge(k, port):
	s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	s.bind(("127.0.0.1", port))
	s.setblocking(False)
	to = None

	def heard(data):
		if to:
			s.sendto(plain(data), to)
	k.heard = heard
	while True:
		k.run(0.002)
		try:
			message, to = s.recvfrom(65536)
		except BlockingIOError:
			continue
		data = packets(message)
		k.queue += [data[i:i + 64] for i in range(0, len(data), 64)]


class Log:
	def __init__(self):
		self.at = 0			# after what was found last

	def has(self, path, text):
		try:
			with open(path, "rb") as f:
				found = f.read().find(text.encode(), self.at)
		except FileNotFoundError:
			return False
		if found >= 0:
			self.at = found + len(text)
		return found >= 0


def main():
	path, steps = sys.argv[1], sys.argv[2:]
	server = socket.socket(socket.AF_UNIX)
	server.bind(path)
	server.listen(1)
	log = Log()
	# (QEMU may hang before the kernel runs. tests/run-qemu.sh ends it when its time is up,
	# and tries again: the steps wait for a kernel, however long that takes)
	while True:
		try:
			k = Keyboard(server)
			k.run(1)
			k.plug()
			while not k.configured:
				k.run(60, lambda: k.configured)
			break
		except (Gone, ConnectionError):
			print("again", flush=True)
	while steps:
		step = steps.pop(0)
		arg = steps.pop(0) if step in ("wait", "midi", "error", "out", "until", "bridge", "setup") else None
		print("step", step, arg or "", flush=True)
		if step == "wait":
			k.run(int(arg) / 1000)
		elif step == "until":
			text, end = steps.pop(0).replace("_", " "), time.monotonic() + 120
			while not log.has(arg, text) and time.monotonic() < end:
				k.run(0.1)
		elif step == "midi":
			k.queue.append(bytes.fromhex(arg))
			k.run(20, lambda: not k.queue)
		elif step == "error":
			k.queue.append(Status[arg])
			k.run(20, lambda: not k.queue)
		elif step == "setup":
			k.fails = {int(arg): Status[steps.pop(0)]}
		elif step == "out":
			k.out = None if arg == "hang" else Status[arg]
		elif step == "unplug":
			k.unplug()
		elif step in ("plug", "replug"):
			if step == "replug":
				k.unplug()
			k.plug()
			k.run(60, lambda: k.configured)
		elif step == "bridge":
			bridge(k, int(arg))
		else:
			sys.exit("unknown step " + step)
	k.run(100000)


if __name__ == "__main__":
	try:
		main()
	except Gone:
		pass
