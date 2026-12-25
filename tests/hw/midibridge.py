#!/usr/bin/env python3
#
# A serial MIDI port both ways, handed to programs on this computer as MIDI over
# UDP: what comes to 127.0.0.1's UDP port PORT goes to the serial port, and what
# the Pi sends goes back to where the last came from. For
#   tools/lua-sysex.py ... --port udp:127.0.0.1:PORT:OTHER
# and a Pi whose serial MIDI (GPIO14 TX, GPIO15 RX) is on a USB serial adapter.
#
# Usage: tests/hw/midibridge.py [-p PORT] SERIAL     (default PORT 21998)
#   SERIAL: a Windows port from WSL (COM3: through powershell.exe, with no
#   usbipd) or a Linux device (pyserial). It runs until it is stopped.

import argparse
import base64
import os
import socket
import subprocess
import sys

Baud = 31250
Bridge = r"""
$ErrorActionPreference = 'Stop'; $ProgressPreference = 'SilentlyContinue'
$p = New-Object System.IO.Ports.SerialPort '%s',%d,'None',8,'One'
$p.DtrEnable = $true; $p.RtsEnable = $true; $p.WriteTimeout = 3000; $p.ReadBufferSize = 65536
$p.Open(); $p.DiscardInBuffer()
[Console]::Out.WriteLine('READY'); [Console]::Out.Flush()
$in = New-Object System.IO.StreamReader ([Console]::OpenStandardInput())
$line = $in.ReadLineAsync()
$buf = New-Object byte[] 4096
while ($true) {
	$idle = $true
	if ($line.IsCompleted) {
		if ($line.Result -eq $null) { break }
		[byte[]]$b = [Convert]::FromBase64String($line.Result)
		for ($i = 0; $i -lt $b.Length; $i += 64) { $p.Write($b, $i, [Math]::Min(64, $b.Length - $i)) }
		$line = $in.ReadLineAsync(); $idle = $false
	}
	if ($p.BytesToRead -gt 0) {
		$n = $p.Read($buf, 0, $buf.Length)
		[Console]::Out.WriteLine([Convert]::ToBase64String($buf, 0, $n)); [Console]::Out.Flush(); $idle = $false
	}
	if ($idle) { Start-Sleep -Milliseconds 1 }
}
$p.Close()
"""


class Windows:
	def __init__(self, name):
		script = base64.b64encode((Bridge % (name, Baud)).encode("utf-16-le")).decode()
		self.p = subprocess.Popen(["powershell.exe", "-NoProfile", "-NonInteractive", "-EncodedCommand", script],
					  stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
		if self.p.stdout.readline().strip() != b"READY":
			sys.exit("midibridge: cannot open " + name)
		os.set_blocking(self.p.stdout.fileno(), False)
		self.rest = b""

	def write(self, data):
		self.p.stdin.write(base64.b64encode(data) + b"\n")
		self.p.stdin.flush()

	def read(self):
		try:
			self.rest += os.read(self.p.stdout.fileno(), 65536)
		except BlockingIOError:
			return b""
		*lines, self.rest = self.rest.split(b"\n")
		return b"".join(base64.b64decode(x.strip()) for x in lines)


class Linux:
	def __init__(self, name):
		import serial
		self.s = serial.Serial(name, Baud, timeout=0)
		self.s.dtr = self.s.rts = True

	def write(self, data):
		self.s.write(data)

	def read(self):
		return self.s.read(65536)


def main():
	ap = argparse.ArgumentParser()
	ap.add_argument("-p", "--port", type=int, default=21998)
	ap.add_argument("serial")
	a = ap.parse_args()
	link = Linux(a.serial) if a.serial.startswith("/") else Windows(a.serial)
	s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	s.bind(("127.0.0.1", a.port))
	s.settimeout(0.001)
	print("ready", flush=True)
	to = None
	while True:
		try:
			data, to = s.recvfrom(65536)
			link.write(data)
		except socket.timeout:
			pass
		data = link.read()
		if data and to:
			s.sendto(data, to)


if __name__ == "__main__":
	try:
		main()
	except KeyboardInterrupt:
		pass
