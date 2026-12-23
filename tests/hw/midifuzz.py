#!/usr/bin/env python3
#
# MIDI fuzz on the Pi: random MIDI, malformed input mixed in, fed to the
# serial MIDI parser through the console over telnet ("raw ttyS1 HEX...",
# network.telnet = true), so no MIDI interface is needed. Weighted toward the
# operator waves (notes/waves.md): the extension's SysEx (wave,
# amount, width, whole dumps; noise most of all), with DX7 voice dumps and
# parameter changes, notes, CCs, pitch bend, pressure, program changes, real-
# time bytes inside messages, messages cut short and random bytes.
#
# Never sent: anything that writes to the card (a DX7 bank dump or a bank
# extension is saved as a new bank), the script SysEx (F0 7D 4D 44 with a
# command below 0x10: uploads, a reboot), and the CCs of the card's menu
# actions (46-56). System Reset (FF), which puts the state back as at boot,
# only with --system-reset.
#
# Then: all notes off, the console's stats and faults, a chord on every
# channel (the voices it sounds), a full reset (lua-sysex.py's reset
# message, through the same parser) and a chord on channel 1, which must
# sound: the fuzz may have left the TGs in mono mode or on other channels
# (CCs 124-127), as MIDI allows, and the reset must bring them back.
#
# Usage: tests/hw/midifuzz.py [-t SECONDS] [-s SEED] [-r BYTES_PER_S]
#                             [--system-reset] [-l LOGFILE]
#   needs $MINIDEXED_IP. The console's log goes to LOGFILE (default
#   qemu/out/hw/midifuzz.log). Exit status 0 if no event was dropped or
#   failed, nothing was caught as a fault, the console stayed up (no
#   reboot) and channel 1 sounds after the reset.

import argparse
import os
import random
import re
import sys
import threading
import time

HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(os.path.dirname(HERE))
sys.path.insert(0, os.path.join(REPO, "tools"))
import hwconsole  # noqa: E402

Ours = [0xF0, 0x7D, 0x4D, 0x44]
MenuCCs = range(46, 57)	# (midi.cc's defaults: action:...)
Waves = list(range(12)) + list(range(16, 24))	# the built-in ones (notes/waves.md §5.1)


class Fuzz:
	def __init__(self, seed, system_reset):
		self.R = random.Random(seed)
		self.system_reset = system_reset
		self.held = set()		# (channel, note)
		self.counts = {}
		self.gens = [(self.note_on, 30), (self.note_off, 25), (self.cc, 10), (self.misc, 8),
			     (self.dx7_param, 5), (self.ext_param, 12), (self.ext_dump, 3),
			     (self.ext_request, 0.5), (self.voice_dump, 1), (self.dump_request, 0.3),
			     (self.garbage, 1.5)]
		self.total = sum(w for _, w in self.gens)

	def count(self, k):
		self.counts[k] = self.counts.get(k, 0) + 1

	def d7(self):
		return self.R.randrange(128)

	def channel(self):			# mostly the first few
		return self.R.choice([0, 0, 0, 1, 2, 3, self.R.randrange(16)])

	def note_on(self):
		ch = self.channel()
		n = self.R.randrange(128) if self.R.random() < 0.2 else self.R.randrange(36, 96)
		self.held.add((ch, n))
		self.count("note on")
		return [0x90 | ch, n, self.R.randrange(1, 128)]

	def note_off(self):
		if not self.held:
			return self.note_on()
		ch, n = self.R.choice(sorted(self.held))
		self.held.discard((ch, n))
		self.count("note off")
		return [0x90 | ch, n, 0] if self.R.random() < 0.3 else [0x80 | ch, n, self.d7()]

	def cc(self):
		c = self.R.randrange(128)
		while c in MenuCCs:
			c = self.R.randrange(128)
		self.count("cc")
		return [0xB0 | self.R.randrange(16), c, self.d7()]

	def misc(self):
		k, ch = self.R.randrange(4), self.R.randrange(16)
		self.count("bend, pressure, program")
		return ([0xE0 | ch, self.d7(), self.d7()], [0xD0 | ch, self.d7()],
			[0xA0 | ch, self.d7(), self.d7()], [0xC0 | ch, self.d7()])[k]

	def dx7_param(self):
		p = self.R.randrange(156)
		self.count("DX7 parameter")
		v = self.R.randrange(100) if self.R.random() < 0.9 else self.d7()
		return [0xF0, 0x43, 0x10 | self.R.randrange(4), (p >> 7) & 3, p & 0x7F, v, 0xF7]

	def ext_param(self):			# F0 7D 4D 44 11 0n op ff xx F7
		R = self.R
		op = R.randrange(6) if R.random() < 0.95 else self.d7()
		r = R.random()
		if r < 0.35:			# the noise
			ff, xx = 0, 11
		elif r < 0.55:			# p1, p2: its amount and width
			ff, xx = R.choice([1, 2]), R.randrange(100)
		elif r < 0.75:			# a built-in wave
			ff, xx = 0, R.choice(Waves)
		else:
			ff, xx = (R.randrange(13) if R.random() < 0.9 else self.d7()), self.d7()
		self.count("extension parameter")
		return Ours + [0x11, self.channel(), op, ff, xx, 0xF7]

	@staticmethod
	def checksum(data):
		return -sum(data) & 0x7F

	def ext_dump(self):			# F0 7D 4D 44 10 0n vv <54 or 78> cs F7
		R, body = self.R, []
		version = R.choice([1, 2, 2, 2])	# (1: before the DX7II's features)
		for _ in range(6):
			op = [R.choice([0, 11, 11, R.choice(Waves), self.d7()]), R.randrange(100),
			      R.randrange(100), R.randrange(8), R.randrange(3), R.randrange(64),
			      R.randrange(16), R.randrange(8), R.randrange(4)]
			if version == 2:	# key curve, random pitch, pitch EG range, velocity
				op += [R.randrange(17), R.randrange(8), R.randrange(4), R.randrange(2)]
			body += [self.d7() for _ in op] if R.random() < 0.05 else op
		cs = self.checksum(body) if R.random() < 0.9 else self.d7()
		self.count("extension dump")
		return Ours + [0x10, R.randrange(4), version if R.random() < 0.95 else self.d7()] + body + [cs, 0xF7]

	def ext_request(self):
		self.count("extension request")
		return Ours + [0x12, self.R.randrange(4), 0xF7]

	def voice_dump(self):
		body = [self.R.randrange(100) for _ in range(155)]
		if self.R.random() < 0.5:
			body[134] = self.R.randrange(32)	# the algorithm
		cs = self.checksum(body) if self.R.random() < 0.9 else self.d7()
		self.count("DX7 voice dump")
		return [0xF0, 0x43, self.R.randrange(4), 0x00, 0x01, 0x1B] + body + [cs, 0xF7]

	def dump_request(self):
		self.count("DX7 dump request")
		return [0xF0, 0x43, 0x20 | self.R.randrange(4), 0x00, 0xF7]

	def garbage(self):
		b = [self.R.randrange(256) for _ in range(self.R.randrange(1, 40))]
		b = [0x7C if x == 0x7D else x for x in b]	# never our SysEx's header
		if not self.system_reset:
			b = [0xFE if x == 0xFF else x for x in b]
		self.count("random bytes")
		return b

	def message(self):
		x = self.R.random() * self.total
		for g, w in self.gens:
			x -= w
			if x < 0:
				break
		m = g()
		if len(m) > 1 and self.R.random() < 0.02:	# cut short
			m = m[:self.R.randrange(1, len(m))]
			self.count("cut short")
		if len(m) > 1 and self.R.random() < 0.05:	# a real-time byte inside
			i = self.R.randrange(1, len(m))
			m = m[:i] + [self.R.choice([0xF8, 0xFA, 0xFB, 0xFC, 0xFE])] + m[i:]
			self.count("real-time inside")
		return m


class Pi:
	"""The console over telnet: commands out, the log saved and kept."""

	def __init__(self, ip, logfile):
		self.port = hwconsole.TelnetPort("tcp:" + ip, 60)
		self.log = open(logfile, "w", encoding="latin-1")
		self.lines = []
		self.closed = False
		self.stop = False
		self.reader = threading.Thread(target=self.read, daemon=True)
		self.reader.start()

	def read(self):
		reader = hwconsole.LineReader(self.port)
		while not self.stop:
			done = reader.read()
			if done is None:
				self.closed = True
				self.log.write("*** the console closed (a reboot?)\n")
				return
			for line in done:
				self.log.write(line + "\n")
				self.lines.append(line)

	def cmd(self, text, pause=0.0):
		self.port.write(text.encode("latin-1") + b"\n")
		time.sleep(pause)

	def midi(self, data):
		# (a console line holds 1023 characters: 300 bytes at a time)
		for i in range(0, len(data), 300):
			self.cmd("raw ttyS1 " + " ".join("%02X" % b for b in data[i:i + 300]))

	def ask(self, command, pattern, wait=1.0):
		"""The last line matching pattern after the command (None if none)."""
		n = len(self.lines)
		self.cmd(command, wait)
		for line in reversed(self.lines[n:]):
			if re.search(pattern, line):
				return line
		return None

	def close(self):
		self.stop = True
		time.sleep(0.3)
		self.port.close()
		self.log.close()


def main():
	ap = argparse.ArgumentParser(description="MIDI fuzz on the Pi over the telnet console")
	ap.add_argument("-t", type=float, default=600, help="seconds (default 600)")
	ap.add_argument("-s", type=int, default=None, help="seed (default: the time)")
	ap.add_argument("-r", type=float, default=3000, help="bytes a second at most (default 3000, serial MIDI's)")
	ap.add_argument("--system-reset", action="store_true", help="System Reset (FF) among the random bytes")
	ap.add_argument("-l", default=os.path.join(REPO, "qemu", "out", "hw", "midifuzz.log"))
	a = ap.parse_args()
	ip = os.environ.get("MINIDEXED_IP")
	if not ip:
		sys.exit("midifuzz.py: set MINIDEXED_IP")
	seed = a.s if a.s is not None else int(time.time())
	os.makedirs(os.path.dirname(a.l), exist_ok=True)
	print(f"midifuzz: seed {seed}, {a.t:.0f} s, the log in {a.l}", flush=True)

	f = Fuzz(seed, a.system_reset)
	pi = Pi(ip, a.l)
	pi.cmd("trace midi off", 0.5)
	start, sent, mark = time.time(), 0, 60
	while time.time() - start < a.t and not pi.closed:
		burst = []
		for _ in range(f.R.choice([1, 1, 2, 4, 8, 16])):	# chords, runs
			burst += f.message()
		pi.midi(burst)
		sent += len(burst)
		pause = len(burst) / a.r
		if f.R.random() < 0.05:
			pause += f.R.random() * 0.5			# quiet now and then
		time.sleep(pause)
		if len(f.held) > 200:
			pi.midi(sum((f.note_off() for _ in range(100)), []))
		if time.time() - start > mark:
			mark += 60
			print(f"midifuzz: {int(time.time() - start)} s, {sent} bytes", flush=True)

	ok = not pi.closed
	for ch in range(16):			# sound off, controllers reset, notes off
		pi.midi([0xB0 | ch, 120, 0, 0xB0 | ch, 121, 0, 0xB0 | ch, 123, 0])
	time.sleep(2)
	events = pi.ask("stats", r"events: ", 0.5)
	print(events, flush=True)
	m = re.search(r"dropped (\d+)", events or "")
	ok = ok and m is not None and m.group(1) == "0"
	n = len(pi.lines)
	pi.cmd("faults", 1.5)
	faults = [line for line in pi.lines[n:] if re.search(r"lua: faults: ", line)]
	for line in faults:
		print(line)
	m = re.search(r"events failed (\d+)", " ".join(faults))
	# (any other line is a place where a fault was caught)
	ok = ok and m is not None and m.group(1) == "0" and len(faults) == 1

	def chord(channels):
		for c in channels:
			pi.midi([0x90 | c, 60, 100, 0x90 | c, 64, 100, 0x90 | c, 67, 100])
		time.sleep(0.5)
		line = pi.ask("stats", r"voices sounding", 1)
		print("a chord on channel%s %s: %s" % ("s" if len(channels) > 1 else "",
		      ",".join(str(c + 1) for c in channels), line), flush=True)
		for c in channels:
			pi.midi([0x80 | c, 60, 0, 0x80 | c, 64, 0, 0x80 | c, 67, 0])
		time.sleep(3)
		return line

	chord(range(16))
	pi.midi(Ours + [0x05, 0x00, 0xF7])	# a full reset (lua-sysex.py reset)
	time.sleep(12)
	line = chord([0])
	ok = ok and line is not None and re.search(r"\d+:[1-9]\d*/", line) is not None
	ok = ok and not pi.closed
	pi.close()
	print(f"midifuzz: {sent} bytes; " + ", ".join(f"{k} {v}" for k, v in sorted(f.counts.items())))
	print("midifuzz: PASSED" if ok else "midifuzz: FAILED")
	sys.exit(0 if ok else 1)


if __name__ == "__main__":
	main()
