#!/usr/bin/env python3
#
# Sends MIDI to MiniDexed's serial MIDI input (the Pi's UART: GPIO15 is RX),
# through a USB serial adapter, to test serial MIDI on real hardware without
# a MIDI interface. The Pi's cmdline.txt must not have logdev=ttyS1, or the
# UART is the log and serial MIDI is off; watch what arrives with the console
# command "trace midi on" (over telnet, network.telnet = true).
#
# Usage: tools/serialmidi.py [-p PORT] [-b BAUD] COMMAND ...
#   send HEX...                       raw bytes, e.g. send 90 3C 64
#   note [-c CH] [-v VEL] [-d SECS] [-g SECS] NOTE...
#                                     play the notes one after another: C4,
#                                     F#3, Bb5 or a number (60 = C4); CH 1-16
#   chord [-c CH] [-v VEL] [-d SECS] NOTE...
#                                     play the notes together
#   cc [-c CH] CONTROLLER VALUE       a control change
#   pc [-c CH] PROGRAM                a program change (0-127)
#   syx [-i MS] FILE                  the SysEx messages of a .syx file, MS
#                                     apart (default 50)
#   play [-t FACTOR] FILE             a standard MIDI file (format 0 or 1),
#                                     FACTOR times its tempo
#   panic                             all sound off, reset controllers and all
#                                     notes off on the 16 channels
#
# Ctrl-C during note, chord or play sends the panic messages before it ends.
#
# PORT: default $MINIDEXED_MIDI_SERIAL, then $MINIDEXED_SERIAL, then
# /dev/ttyUSB0. A Linux device goes through pyserial (pip install pyserial).
# A Windows port name (COM3) from WSL goes through powershell.exe on the
# Windows side, so the adapter needs no usbipd. The adapter's DTR and RTS are
# asserted: some (the Raspberry Pi Debug Probe) take only one write without.

import argparse
import base64
import os
import re
import subprocess
import sys
import time

Baud = 31250
# Closing the port can drop bytes still in the adapter: a pause before it
DrainSeconds = 0.1

# The Windows side of a COM port from WSL: reads lines of hex from stdin and
# writes each line's bytes at once; "READY" once the port is open
Bridge = r"""
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
try {
	$p = New-Object System.IO.Ports.SerialPort '%PORT%',%BAUD%,'None',8,'One'
	$p.DtrEnable = $true; $p.RtsEnable = $true; $p.WriteTimeout = 2000
	$p.Open()
} catch { [Console]::Out.WriteLine("ERR " + $_.Exception.Message); exit 2 }
[Console]::Out.WriteLine('READY'); [Console]::Out.Flush()
while ($null -ne ($line = [Console]::In.ReadLine())) {
	if ($line.Length -eq 0) { continue }
	[byte[]]$b = $line.Split(' ') | ForEach-Object { [Convert]::ToByte($_, 16) }
	try { $p.Write($b, 0, $b.Length) }
	catch { [Console]::Out.WriteLine("ERR " + $_.Exception.Message); [Console]::Out.Flush() }
}
# Closing drops what the adapter has not sent yet: wait for it
while ($p.BytesToWrite -gt 0) { Start-Sleep -Milliseconds 5 }
Start-Sleep -Milliseconds %DRAIN%
$p.Close()
"""


class PowerShellPort:
	def __init__(self, name, baud):
		script = (Bridge.replace("%PORT%", name).replace("%BAUD%", str(baud))
		          .replace("%DRAIN%", str(int(DrainSeconds * 1000))))
		# The script goes on the command line, so stdin carries only the data
		encoded = base64.b64encode(script.encode("utf-16-le")).decode()
		try:
			self.p = subprocess.Popen(
				["powershell.exe", "-NoProfile", "-NonInteractive", "-EncodedCommand", encoded],
				stdin=subprocess.PIPE, stdout=subprocess.PIPE,
				stderr=subprocess.DEVNULL, text=True,
				# Ctrl-C must not reach it: the panic is sent through it
				start_new_session=True)
		except FileNotFoundError:
			fail(f"cannot open {name}: no powershell.exe (a COM port needs WSL)")
		line = self.p.stdout.readline().strip()
		if line != "READY":
			fail(f"cannot open {name}: {line[4:] if line.startswith('ERR ') else 'no answer'}")

	def write(self, data):
		# In pieces: each must go out within the port's write timeout (2 s;
		# 64 bytes take 20 ms at 31250 baud)
		for i in range(0, len(data), 64):
			self.p.stdin.write(" ".join(f"{b:02X}" for b in data[i:i + 64]) + "\n")
		self.p.stdin.flush()

	def close(self):
		self.p.stdin.close()
		try:
			out = self.p.stdout.read()
			self.p.wait(timeout=10)
		except subprocess.TimeoutExpired:
			self.p.kill()
			out = ""
		for line in out.splitlines():
			if line.startswith("ERR "):
				print(f"serialmidi: {line[4:]}", file=sys.stderr)


class PySerialPort:
	def __init__(self, name, baud):
		try:
			import serial
		except ImportError:
			fail("needs pyserial: pip install pyserial (or apt install python3-serial)")
		try:
			self.s = serial.Serial(name, baud, write_timeout=None)
			self.s.dtr = True
			self.s.rts = True
		except serial.SerialException as e:
			fail(f"cannot open {name}: {e}")

	def write(self, data):
		self.s.write(bytes(data))
		self.s.flush()

	def close(self):
		self.s.flush()
		time.sleep(DrainSeconds)
		self.s.close()


def fail(message):
	print(f"serialmidi: {message}", file=sys.stderr)
	sys.exit(2)


def open_port(name, baud):
	if re.fullmatch(r"COM\d+", name, re.IGNORECASE) and sys.platform != "win32":
		return PowerShellPort(name.upper(), baud)
	return PySerialPort(name, baud)


NoteNames = {"C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11}


def note_number(text):
	if text.isdigit():
		n = int(text)
	else:
		m = re.fullmatch(r"([A-Ga-g])([#b]?)(-?\d+)", text)
		if not m:
			raise argparse.ArgumentTypeError(f"not a note: {text}")
		n = NoteNames[m[1].upper()] + {"#": 1, "b": -1, "": 0}[m[2]] + 12 * (int(m[3]) + 1)
	if not 0 <= n <= 127:
		raise argparse.ArgumentTypeError(f"note out of range: {text}")
	return n


def channel(text):
	c = int(text)
	if not 1 <= c <= 16:
		raise argparse.ArgumentTypeError("channel is 1 to 16")
	return c - 1


def data_byte(text):
	v = int(text, 0)
	if not 0 <= v <= 127:
		raise argparse.ArgumentTypeError("a value is 0 to 127")
	return v


def hex_byte(text):
	v = int(text, 16)
	if not 0 <= v <= 255:
		raise argparse.ArgumentTypeError(f"not a byte: {text}")
	return v


def panic(port):
	for ch in range(16):
		port.write([0xB0 | ch, 120, 0, 0xB0 | ch, 121, 0, 0xB0 | ch, 123, 0])


def syx_messages(data):
	"""The F0 ... F7 messages of a .syx file."""
	messages, start = [], None
	for i, b in enumerate(data):
		if b == 0xF0:
			start = i
		elif b == 0xF7 and start is not None:
			messages.append(data[start:i + 1])
			start = None
	return messages


def read_vlq(data, pos):
	value = 0
	while True:
		b = data[pos]
		pos += 1
		value = (value << 7) | (b & 0x7F)
		if not b & 0x80:
			return value, pos


def midi_file_events(data):
	"""The events of a standard MIDI file as (seconds, bytes), in time order."""
	if data[:4] != b"MThd":
		raise ValueError("not a standard MIDI file")
	fmt, ntracks, division = (int.from_bytes(data[i:i + 2], "big") for i in (8, 10, 12))
	if fmt == 2:
		raise ValueError("format 2 (independent sequences) is not played")
	if division & 0x8000:
		fps = 256 - (division >> 8)
		tick_seconds = 1 / (fps * (division & 0xFF))
		ppq = None
	else:
		ppq = division
	pos = 8 + int.from_bytes(data[4:8], "big")
	events = []		# (tick, order, kind, payload): kind "tempo" or "midi"
	order = 0
	for _ in range(ntracks):
		if data[pos:pos + 4] != b"MTrk":
			raise ValueError("bad track chunk")
		end = pos + 8 + int.from_bytes(data[pos + 4:pos + 8], "big")
		pos += 8
		tick, status = 0, None
		while pos < end:
			delta, pos = read_vlq(data, pos)
			tick += delta
			b = data[pos]
			if b == 0xFF:
				kind = data[pos + 1]
				length, pos = read_vlq(data, pos + 2)
				if kind == 0x51 and length == 3:
					events.append((tick, order, "tempo", int.from_bytes(data[pos:pos + 3], "big")))
				pos += length
				if kind == 0x2F:
					break
			elif b in (0xF0, 0xF7):
				length, pos = read_vlq(data, pos + 1)
				payload = data[pos:pos + length]
				events.append((tick, order, "midi", bytes([0xF0]) + payload if b == 0xF0 else payload))
				pos += length
			else:
				if b & 0x80:
					status = b
					pos += 1
				if status is None:
					raise ValueError("data before a status byte")
				n = 1 if status & 0xF0 in (0xC0, 0xD0) else 2
				events.append((tick, order, "midi", bytes([status]) + data[pos:pos + n]))
				pos += n
			order += 1
		pos = end
	events.sort(key=lambda e: (e[0], e[1]))
	out, seconds, last_tick, tempo = [], 0.0, 0, 500000
	for tick, _, kind, payload in events:
		if ppq:
			seconds += (tick - last_tick) * tempo / 1e6 / ppq
		else:
			seconds += (tick - last_tick) * tick_seconds
		last_tick = tick
		if kind == "tempo":
			tempo = payload
		else:
			out.append((seconds, payload))
	return out


def main():
	ap = argparse.ArgumentParser(description="Send MIDI to MiniDexed's serial MIDI input.")
	ap.add_argument("-p", "--port", default=os.environ.get(
		"MINIDEXED_MIDI_SERIAL", os.environ.get("MINIDEXED_SERIAL", "/dev/ttyUSB0")))
	ap.add_argument("-b", "--baud", type=int, default=Baud)
	sub = ap.add_subparsers(dest="cmd", required=True)
	p = sub.add_parser("send")
	p.add_argument("bytes", nargs="+", type=hex_byte)
	for name in ("note", "chord"):
		p = sub.add_parser(name)
		p.add_argument("-c", "--channel", type=channel, default=0)
		p.add_argument("-v", "--velocity", type=data_byte, default=100)
		p.add_argument("-d", "--duration", type=float, default=0.5)
		if name == "note":
			p.add_argument("-g", "--gap", type=float, default=0.05)
		p.add_argument("notes", nargs="+", type=note_number)
	p = sub.add_parser("cc")
	p.add_argument("-c", "--channel", type=channel, default=0)
	p.add_argument("controller", type=data_byte)
	p.add_argument("value", type=data_byte)
	p = sub.add_parser("pc")
	p.add_argument("-c", "--channel", type=channel, default=0)
	p.add_argument("program", type=data_byte)
	p = sub.add_parser("syx")
	p.add_argument("-i", "--interval", type=float, default=50)
	p.add_argument("file")
	p = sub.add_parser("play")
	p.add_argument("-t", "--tempo", type=float, default=1.0)
	p.add_argument("file")
	sub.add_parser("panic")
	args = ap.parse_args()

	events = None
	if args.cmd == "play":
		try:
			with open(args.file, "rb") as f:
				events = midi_file_events(f.read())
		except (OSError, ValueError, IndexError) as e:
			fail(f"{args.file}: {e}")
	if args.cmd == "syx":
		try:
			with open(args.file, "rb") as f:
				messages = syx_messages(f.read())
		except OSError as e:
			fail(str(e))
		if not messages:
			fail(f"{args.file}: no SysEx messages")

	port = open_port(args.port, args.baud)
	try:
		if args.cmd == "send":
			port.write(args.bytes)
		elif args.cmd == "note":
			for n in args.notes:
				port.write([0x90 | args.channel, n, args.velocity])
				time.sleep(args.duration)
				port.write([0x80 | args.channel, n, 0])
				time.sleep(args.gap)
		elif args.cmd == "chord":
			for n in args.notes:
				port.write([0x90 | args.channel, n, args.velocity])
			time.sleep(args.duration)
			for n in args.notes:
				port.write([0x80 | args.channel, n, 0])
		elif args.cmd == "cc":
			port.write([0xB0 | args.channel, args.controller, args.value])
		elif args.cmd == "pc":
			port.write([0xC0 | args.channel, args.program])
		elif args.cmd == "syx":
			for i, m in enumerate(messages):
				if i:
					time.sleep(args.interval / 1000)
				port.write(m)
			print(f"serialmidi: {len(messages)} SysEx messages sent")
		elif args.cmd == "play":
			start = time.monotonic()
			for seconds, payload in events:
				wait = start + seconds / args.tempo - time.monotonic()
				if wait > 0:
					time.sleep(wait)
				port.write(payload)
		elif args.cmd == "panic":
			panic(port)
	except KeyboardInterrupt:
		panic(port)
		print("serialmidi: stopped, panic sent", file=sys.stderr)
	finally:
		port.close()


if __name__ == "__main__":
	main()
