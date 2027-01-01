#!/usr/bin/env python3
#
# Sends OSC messages to MiniDexed (network.osc = true; lua/osc.lua lists
# the addresses) and prints any answer (/get, /ping).
#
# Usage: tools/osc.py [--ip IP] [--port 8000] [--wait S] ADDRESS [ARG...] [, ADDRESS ...]
#
#   tools/osc.py /ping
#   tools/osc.py /midi/note 1 60 100 , /midi/note 1 60 0
#   tools/osc.py /tg/1/cutoff/norm 0.5f
#   tools/osc.py /get/tg/1/cutoff
#   tools/osc.py /action/perf/3
#
# An argument is an int (60), a float (0.5, or 1f: a float even when
# whole), true or false, or else a string. "," separates messages, sent
# --delay seconds apart (default 0.1). Answers come to the port the
# messages are sent from, unless network.osc_reply_port says otherwise.
# Status 1 if a /ping or a /get had no answer.
# IP: --ip, else $MINIDEXED_IP.

import argparse
import os
import socket
import struct
import sys
import time


def pad(b):
	return b + b"\0" * (4 - len(b) % 4)


def message(address, args):
	types, data = ",", b""
	for a in args:
		if a in ("true", "false"):
			types += "T" if a == "true" else "F"
			continue
		try:
			if a.endswith("f"):
				raise ValueError
			v = int(a, 0)
			types, data = types + "i", data + struct.pack(">i", v)
			continue
		except ValueError:
			pass
		try:
			v = float(a[:-1] if a.endswith("f") else a)
			types, data = types + "f", data + struct.pack(">f", v)
			continue
		except ValueError:
			pass
		types, data = types + "s", data + pad(a.encode())
	return pad(address.encode()) + pad(types.encode()) + data


def parse(p):
	def string(i):
		z = p.index(b"\0", i)
		return p[i:z].decode(errors="replace"), i + (z - i + 4) // 4 * 4
	address, i = string(0)
	if i >= len(p):
		return address, []
	types, i = string(i)
	out = []
	for t in types[1:]:
		if t == "i":
			out.append(struct.unpack(">i", p[i:i + 4])[0]); i += 4
		elif t == "f":
			out.append(round(struct.unpack(">f", p[i:i + 4])[0], 6)); i += 4
		elif t == "s":
			s, i = string(i); out.append(s)
		elif t in "TF":
			out.append(t == "T")
		else:
			out.append(f"<{t}>")
	return address, out


def main():
	ap = argparse.ArgumentParser(description="Send OSC to MiniDexed")
	ap.add_argument("--ip", default=os.environ.get("MINIDEXED_IP"))
	ap.add_argument("--port", type=int, default=8000)
	ap.add_argument("--wait", type=float, default=0.5, help="s to wait for answers")
	ap.add_argument("--delay", type=float, default=0.1, help="s between messages")
	ap.add_argument("words", nargs=argparse.REMAINDER, help="ADDRESS [ARG...] [, ADDRESS ...] (after the options)")
	a = ap.parse_args()
	if not a.ip:
		ap.error("--ip or $MINIDEXED_IP")
	if not a.words:
		ap.error("no message")

	msgs, cur = [], []
	for w in a.words + [","]:
		if w == ",":
			if cur:
				msgs.append(cur)
			cur = []
		else:
			cur.append(w)

	s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
	s.bind(("", 0))
	for k, m in enumerate(msgs):
		if not m[0].startswith("/"):
			sys.exit(f"osc: not an address: {m[0]}")
		s.sendto(message(m[0], m[1:]), (a.ip, a.port))
		if k + 1 < len(msgs):
			time.sleep(a.delay)
	s.settimeout(0.1)
	end = time.monotonic() + a.wait
	asked = sum(m[0] == "/ping" or m[0].startswith("/get/") for m in msgs)
	answers = 0
	while time.monotonic() < end:
		try:
			p, _ = s.recvfrom(2048)
		except socket.timeout:
			continue
		address, args = parse(p)
		print(address, *args)
		answers += 1
	if asked and not answers:
		sys.exit("osc: no answer")


if __name__ == "__main__":
	main()
