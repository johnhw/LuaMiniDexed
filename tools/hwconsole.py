#!/usr/bin/env python3
#
# The serial debug console of MiniDexed on real hardware (notes/testing.md),
# for scripts and for typing. The Pi's cmdline.txt must have logdev=ttyS1
# (tools/make-hw-sd.sh writes it): the log comes out of GPIO14 and the Lua
# console (src/lua/console.lua) reads commands from GPIO15, at 115200 baud.
#
# Usage: tools/hwconsole.py [-p PORT] [-w SECS] COMMAND ...
#   -w SECS                         over telnet, how long to try to connect (default 60: the Pi may be
#                                   restarting); -t below counts from then
#   log  [-t SECS] [-u REGEX]       print the log, until a line matches REGEX
#                                   or SECS have passed
#   send [-t SECS] [-u REGEX] LINE...
#                                   send console command lines, then print the
#                                   log as log does (default: 2 s)
#   run  [-t SECS] [--no-reboot] FILE
#                                   reboot the Pi, wait for Lua to start, send
#                                   the command file and print the log until
#                                   "quit" ("luaapi: Exit (", which reboots the
#                                   hardware) or SECS (default 60): what
#                                   qemu/run.sh -i does in QEMU
#   term                            type commands; the log is shown as it comes
#                                   (Ctrl-D or Ctrl-C ends)
#
# PORT: default $MINIDEXED_SERIAL, else /dev/ttyUSB0. On WSL2 attach the USB
# serial adapter first (usbipd-win on Windows: usbipd attach --wsl --busid X).
# tcp:HOST[:PORT] is the console over telnet instead (network.telnet = true;
# port 23): no logdev needed, the UART stays free for serial MIDI. It sees
# only what is logged while connected: run waits for the Pi to go away and
# come back instead of reading the boot log.
#
# Exit status: 0 if REGEX (log, send) or the exit line (run) was seen, 1 if
# the time ran out first, 2 if the port cannot be opened. Into a pipe whose
# reader goes (| head) send and run go on to their end; a log without -t ends.

import argparse
import os
import re
import sys
import threading
import time

import socket

Baud = 115200
# Circle's UART receive buffer holds 2048 bytes until the console reads it;
# a pause after each line keeps far below that
LinePause = 0.02
BootLine = re.compile(r"logger: Circle .* started")
ReadyLine = re.compile(r"Lua main started|Safe mode")
ExitLine = re.compile(r"luaapi: Exit \(")
# Over telnet: the console runs the lines in turn, so its echo of quit comes
# after everything before it (the exit line itself may not get out)
TelnetExitLine = re.compile(r"luaapi: Exit \(|lua: > quit\b")
Uptime = re.compile(r"^(\d+):(\d\d):(\d\d)\.\d+ lua: booted\b")
SettledUptime = 12	# s: a Pi up for less is not rebooted yet (cmd_run)


class Output:
	"""stdout that may lose its reader (... | head): what runs goes on to its end, its exit status its own, and what
	it says after that is lost. Each text goes out at once, into a pipe too. tools/deploy.py uses it"""

	def __init__(self, out):
		self.out = out
		self.gone = False

	def write(self, text):
		try:
			self.out.write(text)
			self.out.flush()
		except BrokenPipeError:
			self.gone = True	# (and what is started from here writes to nobody too)
			nobody = os.open(os.devnull, os.O_WRONLY)
			os.dup2(nobody, self.out.fileno())
			os.close(nobody)
		return len(text)

	def flush(self):
		pass			# (done)

	def __getattr__(self, name):
		return getattr(self.out, name)


class SerialPort:
	def __init__(self, port):
		try:
			import serial
		except ImportError:
			given = "" if "MINIDEXED_SERIAL" in os.environ else (
				" (no port was given, so the default; over the network: -p tcp:THE_PI's_ADDRESS,"
				" or MINIDEXED_SERIAL=tcp:...)")
			sys.exit(f"hwconsole: {port} is a serial port, which needs pyserial: pip install pyserial"
				 f" (or apt install python3-serial){given}")
		self.error = serial.SerialException
		try:
			self.s = serial.Serial(port, Baud, timeout=0.1)
		except serial.SerialException as e:
			print(f"hwconsole: cannot open {port}: {e}", file=sys.stderr)
			sys.exit(2)

	def read(self):
		"""Bytes (b"" if none came within 0.1 s), or None once the port went away."""
		try:
			return self.s.read(4096)
		except self.error:
			return None

	def write(self, data):
		self.s.write(data)
		self.s.flush()

	def reset_input(self):
		self.s.reset_input_buffer()


# Telnet's option negotiation (IAC, a verb, an option) and an escaped 255
Telnet = re.compile(rb"\xff[\xfb-\xfe].|\xff\xff", re.S)


TelnetConnectWait = 60		# s to wait for the console when first connecting (-w)


class TelnetPort:
	def __init__(self, port, wait=0):
		host, _, number = port[4:].partition(":")
		self.addr = (host, int(number or 23))
		self.s = None
		if not self.connect(wait):
			print(f"hwconsole: cannot connect to {port}", file=sys.stderr)
			sys.exit(2)

	def connect(self, wait):
		"""Connects, trying again for wait seconds; True if connected."""
		end = time.monotonic() + wait
		while True:
			try:
				self.s = socket.create_connection(self.addr, timeout=3)
				self.s.settimeout(0.1)
				self.greeting()
				return True
			except OSError:
				self.s = None
				if time.monotonic() >= end:
					return False
				time.sleep(1)

	def greeting(self):
		"""Waits for the console's greeting: what is sent before it is lost."""
		got, end = b"", time.monotonic() + 5
		while b"console" not in got and time.monotonic() < end:
			try:
				data = self.s.recv(4096)
			except socket.timeout:
				continue
			if not data:
				raise OSError("closed")
			got += data

	def read(self):
		if self.s is None:
			return None
		try:
			data = self.s.recv(4096)
		except socket.timeout:
			return b""
		except OSError:
			data = b""
		if not data:			# closed (a reboot)
			self.s.close()
			self.s = None
			return None
		return Telnet.sub(b"", data)

	def write(self, data):
		if self.s is not None:
			try:
				self.s.sendall(data.replace(b"\n", b"\r\n"))
			except OSError:
				pass

	def reset_input(self):
		while self.read():
			pass

	def close(self):
		if self.s is not None:
			self.s.close()
			self.s = None


class LineReader:
	"""A port's (SerialPort's, TelnetPort's) bytes as lines of text, each
	without its CR. tools/live.py and tests/hw/midifuzz.py use it too."""

	def __init__(self, port, encoding="latin-1"):
		self.port, self.encoding, self.partial = port, encoding, b""

	def read(self):
		"""The lines completed by one read of the port ([] if none came within
		its timeout), or None once the port went away (a reboot, QEMU's pty
		at exit)."""
		data = self.port.read()
		if data is None:
			return None
		self.partial += data
		*done, self.partial = self.partial.split(b"\n")
		return [raw.rstrip(b"\r").decode(self.encoding, "replace") for raw in done]


class Console:
	def __init__(self, port, wait=TelnetConnectWait):
		self.telnet = port.startswith("tcp:")
		# (the Pi may still be rebooting: a run ends with quit, which reboots it)
		self.s = TelnetPort(port, wait) if self.telnet else SerialPort(port)
		self.reader = LineReader(self.s)

	def lines(self, until=None, timeout=None, echo=True, check=None):
		"""Prints the log's lines (if echo) until one matches until (then
		returns True) or timeout seconds pass (False)."""
		end = None if timeout is None else time.monotonic() + timeout
		while end is None or time.monotonic() < end:
			done = self.reader.read()
			if done is None:
				return False	# the port went away (QEMU's pty at exit, a reboot)
			for line in done:
				if echo:
					print(line, flush=True)
					# (a log with no end, and nobody reads it: it would hold the console for good)
					if timeout is None and getattr(sys.stdout, "gone", False):
						return False
				if check:
					check(line)
				if until is not None and until.search(line):
					return True
		return False

	def send(self, lines):
		for line in lines:
			self.s.write(line.rstrip("\r\n").encode("latin-1") + b"\n")
			time.sleep(LinePause)


def cmd_log(con, a):
	until = re.compile(a.u) if a.u else None
	return con.lines(until, a.t)


def cmd_send(con, a):
	con.send(a.line)
	until = re.compile(a.u) if a.u else None
	found = con.lines(until, a.t)
	return found or until is None


def cmd_run(con, a):
	with open(a.file, encoding="latin-1") as f:
		body = f.read().splitlines()
	end = time.monotonic() + a.t
	if con.telnet:
		# The boot log comes before the console is up: the Pi going away
		# and the console answering again are the reboot
		# A Pi that restarts does not close the connection: it goes quiet
		if not a.no_reboot:
			def seen(line):
				nonlocal up
				m = Uptime.match(line)
				if m:
					up = int(m[1]) * 3600 + int(m[2]) * 60 + int(m[3])
				return m is not None
			con.s.reset_input()
			# (reboots within 10 s of a start count towards a safe boot, with no modules from the
			# card: src/support/bootguard.h. A run after a run's quit came at 9.9 to 10.5 s)
			up = None
			con.send(["", "echo booted"])
			con.lines(re.compile(r"lua: booted"), 5, echo=False, check=seen)
			if up is not None and up < SettledUptime:
				time.sleep(SettledUptime - up)
			con.send(["", "reboot"])
			sent = time.monotonic()
			con.lines(None, 2)
			con.s.close()
			time.sleep(8)
			# Its uptime says it restarted since the reboot was sent: one
			# that started before (a reboot still to come, as after the
			# last run's quit) is waited for
			while True:
				if not con.s.connect(max(1, min(120, end - time.monotonic()))):
					print("hwconsole: the Pi did not come back", file=sys.stderr)
					return False
				con.send(["echo booted"])
				up = None
				con.lines(re.compile(r"lua: booted"), 5, echo=False, check=seen)
				if up is not None and up <= time.monotonic() - sent + 2:
					break
				con.s.close()
				if time.monotonic() > min(end, sent + 150):
					print(f"hwconsole: the Pi did not reboot (uptime {up} s)", file=sys.stderr)
					return False
				time.sleep(3)
	else:
		if not a.no_reboot:
			con.s.reset_input()
			con.send(["", "reboot"])
			if not con.lines(BootLine, min(30, a.t)):
				print("hwconsole: the Pi did not reboot: power-cycle it", file=sys.stderr)
				return False
		if not con.lines(ReadyLine, max(1, end - time.monotonic())):
			print("hwconsole: Lua did not start", file=sys.stderr)
			return False
	# Sent from a thread, so that the log is read meanwhile
	sender = threading.Thread(target=con.send, args=([""] + body,), daemon=True)
	sender.start()
	if con.lines(TelnetExitLine if con.telnet else ExitLine, max(1, end - time.monotonic())):
		con.lines(None, 0.3)	# the last lines before the reboot
		return True
	return False


def cmd_term(con, a):
	def reader():
		con.lines()
	threading.Thread(target=reader, daemon=True).start()
	try:
		for line in sys.stdin:
			con.send([line])
	except KeyboardInterrupt:
		pass
	return True


def main():
	p = argparse.ArgumentParser(description="MiniDexed's serial debug console")
	p.add_argument("-p", default=os.environ.get("MINIDEXED_SERIAL", "/dev/ttyUSB0"),
		       help="serial port (default $MINIDEXED_SERIAL or /dev/ttyUSB0)")
	p.add_argument("-w", type=float, default=TelnetConnectWait,
		       help=f"over telnet, seconds to try to connect (default {TelnetConnectWait})")
	sub = p.add_subparsers(dest="cmd", required=True)
	s = sub.add_parser("log")
	s.add_argument("-t", type=float, default=None)
	s.add_argument("-u")
	s = sub.add_parser("send")
	s.add_argument("-t", type=float, default=2.0)
	s.add_argument("-u")
	s.add_argument("line", nargs="+")
	s = sub.add_parser("run")
	s.add_argument("-t", type=float, default=60.0)
	s.add_argument("--no-reboot", action="store_true")
	s.add_argument("file")
	sub.add_parser("term")
	a = p.parse_args()

	sys.stdout = Output(sys.stdout)
	con = Console(a.p, a.w)
	ok = {"log": cmd_log, "send": cmd_send, "run": cmd_run, "term": cmd_term}[a.cmd](con, a)
	sys.exit(0 if ok else 1)


if __name__ == "__main__":
	main()
