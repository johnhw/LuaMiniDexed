#!/usr/bin/env python3
#
# Live coding: sends user scripts to MiniDexed over FTP, where they run at
# once (lua/live.lua: lua.live_reload), and shows how each went.
#
# Usage: tools/live.py [--ip IP] [--watch] FILE.lua...
#
# Each FILE becomes SD:/lua/scripts/NAME.lua and replaces the script NAME
# that runs. One that does not compile or fails as it loads leaves the one
# before running; so does one whose handlers fail in its first 5 seconds
# (scripts.Probation). With the console over telnet (network.telnet = true)
# the outcome is shown: the log lines of the reload, then a status line
# from the console's "script status NAME". Without it, the files are only
# sent (the display and the fault LED still show an error).
#
#   --watch      keep going: send a file again whenever it is saved, and
#                show the scripts' log lines as they come (Ctrl-C ends)
#   --sync BEATS each reload waits for the next bar line, BEATS a bar
#                (live.sync: 0 at once again); needs the console
#   --bpm BPM    with --sync: the internal tempo, and the transport starts
#                (beat 0, the first bar line: now)
#   --telnet-port PORT   (default 23)
#
# IP: --ip, else $MINIDEXED_IP. FTP's user and password: as tools/deploy.py
# ($MINIDEXED_FTP_USER, $MINIDEXED_FTP_PASSWORD, else admin). The telnet
# console takes one client at a time: close any other first.

import argparse
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import deploy			# noqa: E402 (FTP)
import hwconsole		# noqa: E402 (telnet)

Dir = "lua/scripts"
Settle = 1.0			# s for the reload's log lines to come


def name_of(path):
	return os.path.splitext(os.path.basename(path))[0]


class Log:
	"""The console's log over telnet, or nothing"""

	def __init__(self, ip, port):
		self.t = None
		try:
			self.t = hwconsole.TelnetPort(f"tcp:{ip}:{port}", 0)
			self.reader = hwconsole.LineReader(self.t, "utf-8")
		except SystemExit:
			print(f"live: no console on {ip}:{port} (network.telnet = true, "
			      "and no other client?): sending only", file=sys.stderr)

	def lines(self, seconds):
		"""The complete lines that come within seconds"""
		out, end = [], time.monotonic() + seconds
		while self.t is not None and time.monotonic() < end:
			done = self.reader.read()
			if done is None:
				print("live: the console closed (a reboot?)", file=sys.stderr)
				self.t = None
				break
			out += done
		return out

	def command(self, line):
		if self.t is not None:
			self.t.write(line.encode() + b"\n")


def relevant(line, names):
	"""A log line about the scripts: a reload, an error, a handler failing"""
	if re.search(r"lua: (scripts|live|hooks|sched): ", line) or "fault:" in line:
		return True
	return any(n in line for n in names)


def show(log, seconds, names):
	for line in log.lines(seconds):
		if relevant(line, names):
			print(line)


def send(ftp, log, path):
	name = name_of(path)
	deploy.put(ftp, path, deploy.remote(f"{Dir}/{name}.lua"))
	if log.t is None:
		return
	show(log, Settle, [name])
	log.command(f"script status {name}")
	for line in log.lines(Settle):
		if f"script {name}:" in line:
			print(line[line.index("script "):])
			break


def main():
	ap = argparse.ArgumentParser(description="Live coding: send scripts over FTP")
	ap.add_argument("files", nargs="+", metavar="FILE.lua")
	ap.add_argument("--ip", default=os.environ.get("MINIDEXED_IP"))
	ap.add_argument("--port", type=int, default=21)
	ap.add_argument("--telnet-port", type=int, default=23)
	ap.add_argument("--watch", action="store_true")
	ap.add_argument("--sync", type=float, metavar="BEATS")
	ap.add_argument("--bpm", type=float)
	a = ap.parse_args()
	if not a.ip:
		ap.error("--ip or $MINIDEXED_IP")
	for f in a.files:
		if not f.lower().endswith(".lua") or not os.path.isfile(f):
			ap.error(f"not a .lua file: {f}")

	if a.bpm is not None and a.sync is None:
		ap.error("--bpm goes with --sync")	# (it was ignored: D-O8)
	log = Log(a.ip, a.telnet_port)
	if a.sync is not None:
		if log.t is None:
			sys.exit("live: --sync needs the console (network.telnet = true)")
		bpm = f", {a.bpm:g}" if a.bpm else ""
		log.command(f"lua require('live').sync({a.sync:g}{bpm})")
		show(log, Settle / 2, [])
	names = [name_of(f) for f in a.files]
	ftp = deploy.connect(a.ip, a.port)
	try:
		for f in a.files:
			send(ftp, log, f)
		if not a.watch:
			return
		print("live: watching; Ctrl-C ends")
		mtimes = {f: os.path.getmtime(f) for f in a.files}
		while True:
			show(log, 0.3, names)
			if log.t is None:
				time.sleep(0.3)
			for f in a.files:
				try:
					m = os.path.getmtime(f)
				except OSError:
					continue	# (an editor saving: there again soon)
				if m != mtimes[f]:
					mtimes[f] = m
					try:
						ftp.voidcmd("NOOP")
					except Exception:
						ftp = deploy.connect(a.ip, a.port)
					send(ftp, log, f)
	except KeyboardInterrupt:
		pass
	finally:
		deploy.close(ftp)		# (not BYE: an older kernel reboots on it)


if __name__ == "__main__":
	main()
