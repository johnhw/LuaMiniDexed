#!/usr/bin/env python3
#
# The serial debug console of MiniDexed on real hardware (notes/debug_plan.md),
# for scripts and for typing. The Pi's cmdline.txt must have logdev=ttyS1
# (notes/make-hw-sd.sh writes it): the log comes out of GPIO14 and the Lua
# console (src/lua/console.lua) reads commands from GPIO15, at 115200 baud.
#
# Usage: tools/hwconsole.py [-p PORT] COMMAND ...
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
#
# Exit status: 0 if REGEX (log, send) or the exit line (run) was seen, 1 if
# the time ran out first, 2 if the port cannot be opened.

import argparse
import os
import re
import sys
import threading
import time

try:
	import serial
except ImportError:
	sys.exit("needs pyserial: pip install pyserial (or apt install python3-serial)")

Baud = 115200
# Circle's UART receive buffer holds 2048 bytes until the console reads it;
# a pause after each line keeps far below that
LinePause = 0.02
BootLine = re.compile(r"logger: Circle .* started")
ReadyLine = re.compile(r"Lua main started|Safe mode")
ExitLine = re.compile(r"luaapi: Exit \(")


class Console:
	def __init__(self, port):
		try:
			self.s = serial.Serial(port, Baud, timeout=0.1)
		except serial.SerialException as e:
			print(f"hwconsole: cannot open {port}: {e}", file=sys.stderr)
			sys.exit(2)
		self.partial = b""

	def lines(self, until=None, timeout=None, echo=True):
		"""Yields the log's lines (and prints them, if echo) until one matches
		until (then returns True) or timeout seconds pass (False)."""
		end = None if timeout is None else time.monotonic() + timeout
		while end is None or time.monotonic() < end:
			try:
				data = self.s.read(4096)
			except serial.SerialException:
				return False	# the port went away (QEMU's pty at exit)
			if not data:
				continue
			self.partial += data
			*done, self.partial = self.partial.split(b"\n")
			for raw in done:
				line = raw.rstrip(b"\r").decode("latin-1")
				if echo:
					print(line, flush=True)
				if until is not None and until.search(line):
					return True
		return False

	def send(self, lines):
		for line in lines:
			self.s.write(line.rstrip("\r\n").encode("latin-1") + b"\n")
			self.s.flush()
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
	if not a.no_reboot:
		con.s.reset_input_buffer()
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
	if con.lines(ExitLine, max(1, end - time.monotonic())):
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

	con = Console(a.p)
	ok = {"log": cmd_log, "send": cmd_send, "run": cmd_run, "term": cmd_term}[a.cmd](con, a)
	sys.exit(0 if ok else 1)


if __name__ == "__main__":
	main()
