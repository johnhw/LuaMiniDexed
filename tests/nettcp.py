#!/usr/bin/env python3
# Suite: none
"""Real TCP to the kernel in QEMU, for tests/run-net.sh's case tcp: the console over telnet answers a command, and FTP
takes a file of 300 KB and gives the same one back.

usage: nettcp.py TELNETPORT FTPPORT      (on this computer: QEMU forwards them)
"""
import ftplib
import io
import os
import socket
import sys
import time


def telnet(port):
	until = time.time() + 40                # (the boot)
	while True:
		try:
			s = socket.create_connection(("127.0.0.1", port), 5)
			s.settimeout(5)
			got = s.recv(100)
			if got:
				break
		except OSError:
			pass
		if time.time() > until:
			sys.exit("nettcp: telnet: no greeting")
		time.sleep(0.5)
	s.sendall(b"lua print(6 * 7 .. 'ANSWER')\r\n")
	while b"42ANSWER" not in got and time.time() < until + 10:
		got += s.recv(4096)
	print("telnet: answered" if b"42ANSWER" in got else "telnet: no answer: %r" % got[-200:])
	s.close()


def ftp(port):
	f = ftplib.FTP(timeout=20)
	f.connect("127.0.0.1", port)
	f.login("admin", "admin")
	f.set_pasv(False)                       # (the data's connection is the kernel's to us: no port to forward)
	sent, got = os.urandom(300 * 1024), io.BytesIO()
	f.sendport = lambda host, p: f.sendcmd("PORT 10,0,2,2,%d,%d" % (p >> 8, p & 255))	# (this computer, as QEMU's network has it)
	f.cwd("SD")
	f.storbinary("STOR nettcp.bin", io.BytesIO(sent))
	f.retrbinary("RETR nettcp.bin", got.write)
	f.delete("nettcp.bin")
	f.quit()
	print("ftp: the same file came back" if got.getvalue() == sent else "ftp: another file came back (%d bytes)" % got.tell())


telnet(int(sys.argv[1]))
try:
	ftp(int(sys.argv[2]))
finally:                                        # (the kernel ends, and QEMU with it)
	with socket.create_connection(("127.0.0.1", int(sys.argv[1])), 5) as s:
		s.sendall(b"quit 0\r\n")
		time.sleep(2)
