#!/usr/bin/env python3
"""A made-up Bluetooth chip for the probe in QEMU (src/ble/probe.h; needs a kernel of BLE=1 qemu/build.sh).

It is on the mini UART, QEMU's second serial port, as the Pi's own chip is. It answers HCI commands, takes a firmware file,
and once the kernel advertises is a phone too: connects, finds the MIDI service, plays 100 notes 15 ms apart, and goes. Then "ble off" has to silence it.

Usage: tests/fakebluetooth.py SOCKET [FIRMWARE]
  SOCKET    a unix socket that QEMU listens on: qemu/run.sh ... -- -serial unix:SOCKET,server=on,wait=off
  FIRMWARE  writes a made-up firmware file there first (64 KB), for "ble on FILE", and checks that all of it comes
Says what it saw; status 0 if the notes were taken.
"""
import socket
import struct
import sys
import time

MIDI = bytes.fromhex("f36b109d66f2a9a112416838dbe57277")
HANDLE = 0x40


def firmware():
    data = b"".join(struct.pack("<HBI", 0xFC4C, 254, 0x200000 + i * 250) + bytes((i + j) & 255 for j in range(250))
                    for i in range(250))
    return data + struct.pack("<HBI", 0xFC4E, 4, 0xFFFFFFFF)


class Chip:
    def __init__(self, path):
        end = time.time() + 60
        while True:
            try:
                self.sock = socket.socket(socket.AF_UNIX)
                self.sock.connect(path)
                break
            except OSError:
                if time.time() > end:
                    sys.exit("fakebluetooth: no QEMU at " + path)
                time.sleep(0.2)
        self.buf = b""
        self.loaded = b""
        self.answers = []
        self.advertising = False

    def event(self, code, data):
        self.sock.sendall(bytes([4, code, len(data)]) + data)

    def complete(self, op, data=b""):
        self.event(0x0E, struct.pack("<BHB", 1, op, 0) + data)

    def command(self, op, p):
        version = 9 if self.loaded else 8
        answers = {
            0x1001: struct.pack("<BHBHH", version, 0x17E if self.loaded else 0, version, 305, 0x6119),
            0x1002: bytes(64), 0x1003: bytes.fromhex("bffecffedbff7b87"), 0x1005: struct.pack("<HBHH", 1021, 64, 8, 1),
            0x1009: bytes.fromhex("ac1f00c04543"), 0x2002: struct.pack("<HB", 251, 8), 0x2003: bytes(8), 0x2007: b"\7",
            0x2018: bytes(range(8)), 0xFC14: b"Made up\0".ljust(248, b"\0")}
        if op in (0xFC4C, 0xFC4E):
            self.loaded += struct.pack("<HB", op, len(p)) + p
        if op == 0x200A:
            self.advertising = p[0] == 1
        if op == 0x0C03:
            self.advertising = False
        if op in (0x2013, 0x2016):
            self.event(0x0F, struct.pack("<BBH", 0, 1, op))
        else:
            self.complete(op, answers.get(op, b""))

    def run(self, seconds, until=lambda: False):
        end = time.time() + seconds
        while time.time() < end and not until():
            self.sock.settimeout(max(0.001, min(0.05, end - time.time())))
            try:
                got = self.sock.recv(4096)
                if not got:
                    return False
                self.buf += got
            except socket.timeout:
                pass
            while len(self.buf) >= 4:
                if self.buf[0] == 1:
                    n = 4 + self.buf[3]
                elif self.buf[0] == 2 and len(self.buf) >= 5:
                    n = 5 + struct.unpack_from("<H", self.buf, 3)[0]
                elif self.buf[0] == 2:
                    break
                else:
                    sys.exit("fakebluetooth: a byte %02x where a packet begins" % self.buf[0])
                if len(self.buf) < n:
                    break
                packet, self.buf = self.buf[:n], self.buf[n:]
                if packet[0] == 1:
                    self.command(struct.unpack_from("<H", packet, 1)[0], packet[4:])
                else:
                    self.answers.append(packet[5:])
                    self.event(0x13, struct.pack("<BHH", 1, HANDLE, 1))
        return until()

    def send(self, att):
        data = struct.pack("<HH", len(att), 4) + att
        self.sock.sendall(struct.pack("<BHH", 2, HANDLE | 0x2000, len(data)) + data)

    def ask(self, att):
        self.answers = []
        self.send(att)
        reply = lambda: [a[4:] for a in self.answers if a[2] == 4]
        self.run(2, reply)
        return (reply() or [b""])[0]

    def phone(self):
        self.event(0x3E, bytes([1, 0, HANDLE, 0, 1, 1, 6, 5, 4, 3, 2, 0x41, 12, 0, 0, 0, 200, 0, 0]))
        first, value = 1, 0
        while not value:
            r = self.ask(struct.pack("<BHHH", 8, first, 0xFFFF, 0x2803))
            if r[:1] != b"\x09":
                sys.exit("fakebluetooth: no MIDI service: " + r.hex())
            for i in range(2, len(r), r[1]):
                first = struct.unpack_from("<H", r, i)[0] + 1
                if r[i + 5:i + r[1]] == MIDI:
                    value = struct.unpack_from("<H", r, i + 3)[0]
        subscribed = self.ask(struct.pack("<BHH", 0x12, value + 1, 1)) == b"\x13"
        for i in range(100):
            self.send(struct.pack("<BH", 0x52, value) + bytes([0x80, 0x80, 0x90, 40 + i % 40, 100, 0x81, 40 + i % 40, 0]))
            self.run(0.015)
        alive = self.ask(struct.pack("<BH", 0x0A, value)) == b"\x0b"
        self.event(5, struct.pack("<BHB", 0, HANDLE, 0x13))
        self.advertising = False
        return subscribed and alive


def main():
    made = b""
    if len(sys.argv) > 2:
        made = firmware()
        with open(sys.argv[2], "wb") as f:
            f.write(made)
    chip = Chip(sys.argv[1])
    if not chip.run(120, lambda: chip.advertising):
        sys.exit("fakebluetooth: it did not advertise")
    print("firmware: %d bytes%s" % (len(chip.loaded), "" if chip.loaded == made or not made else ", NOT what was given"))
    played = chip.phone()
    print("played" if played else "the phone was not served")
    print("advertises again" if chip.run(3, lambda: chip.advertising) else "does not advertise again")
    silent = chip.run(60, lambda: not chip.advertising)
    print("silent after ble off" if silent else "it went on advertising")
    chip.run(1)
    sys.exit(not played or not silent or (made != b"" and chip.loaded != made))


main()
