#!/usr/bin/env python3
# -*- coding: utf-8 -*-

"""
Syslog server to receive and display syslog messages from MiniDexed.

Usage: tools/syslogserver.py [--port PORT]
  PORT: the UDP port to listen on (default 8514: the setting
  network.syslog_port's default; MiniDexed sends to network.syslog_server)
Enter (or Ctrl-C) ends it. With no terminal to type at (in the background, its output in a
file) it goes on until it is stopped.
"""

import argparse
import os
import re
import socket
import sys
import time
import threading

class SyslogServer:
    def __init__(self, host='0.0.0.0', port=8514):
        self.host = host
        self.port = port
        self.server = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        self.server.bind((self.host, self.port))
        self.server.settimeout(0.5)  # Set timeout to allow checking self.running
        self.start_time = None
        self.running = True

    def start(self):
        try:
            ip_address = socket.gethostbyname(socket.gethostname())
        except OSError:         # (a computer that does not know its own name)
            ip_address = self.host
        print(f"Syslog server listening on {ip_address}:{self.port}", flush=True)
        if sys.stdin and sys.stdin.isatty():
            threading.Thread(target=self.wait_for_input, daemon=True).start()
        while self.running:
            try:
                data, address = self.server.recvfrom(1024)
                self.handle_message(data)
            except socket.timeout:
                continue  # Check self.running again
            except KeyboardInterrupt:
                self.running = False

    def handle_message(self, data):
        # (without its priority and version, "<30>1 "; a byte that is not UTF-8 is no error)
        message = re.sub(r"^<\d+>\d* ?", "", data.decode("utf-8", "replace")).strip()

        if "Time exceeded (0)" in message:
            return

        if self.start_time is None:
            self.start_time = time.time()
            relative_time = "0:00:00.000"
        else:
            elapsed_time = time.time() - self.start_time
            hours = int(elapsed_time // 3600)
            minutes = int((elapsed_time % 3600) // 60)
            seconds = int(elapsed_time % 60)
            milliseconds = int((elapsed_time % 1) * 1000)
            relative_time = f"{hours:02d}:{minutes:02d}:{seconds:02d}.{milliseconds:03d}"

        print(f"{relative_time} {message}", flush=True)

    def wait_for_input(self):
        print("Press Enter to exit...", flush=True)
        os.read(sys.stdin.fileno(), 1)      # (not input(): its lock, held as this ends, aborted Python)
        self.running = False

if __name__ == "__main__":
    ap = argparse.ArgumentParser(description="Show MiniDexed's syslog messages")
    ap.add_argument("--port", type=int, default=8514,
                    help="UDP port (default 8514, network.syslog_port's default)")
    server = SyslogServer(port=ap.parse_args().port)
    server.start()
    print("Syslog server stopped.")
