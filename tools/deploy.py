#!/usr/bin/env python3
#
# Copy files to and from MiniDexed's SD card over the network (FTP, which
# network.ftp = true starts; debug_plan.md), for the hardware working loop.
#
# Usage: tools/deploy.py [--ip IP] [--port PORT] COMMAND ...
#   lua FILE...        copy Lua modules into SD:/lua/ (where they take the
#                      place of the built-in ones), then "reset" over the
#                      serial console (tools/hwconsole.py): Lua starts again
#                      with them, in a few seconds. Names under src/lua/
#                      keep their folders (src/lua/a/b.lua: SD:/lua/a/b.lua).
#   kernel [FILE]      copy the Pi 4 kernel (default
#                      ~/build/MiniDexed/sdcard/kernel8-rpi4.img) and reboot
#                      (FTP's BYE)
#   put LOCAL REMOTE   copy a file (REMOTE from the card's root, e.g.
#                      minidexed.lua or test/cmd/x.cmd)
#   get REMOTE [LOCAL] copy a file from the card
#   rm REMOTE          delete a file
#   ls [REMOTE]        list a folder
#   reboot             reboot (FTP's BYE)
#
# IP: --ip, else $MINIDEXED_IP (the boot log shows the address). FTP's user
# and password are lua/net.lua's (admin, admin). Closing the connection
# without BYE does not reboot.

import argparse
import ftplib
import os
import subprocess
import sys

User, Password = "admin", "admin"
Root = "/SD"
HERE = os.path.dirname(os.path.abspath(__file__))
SrcLua = os.path.normpath(os.path.join(HERE, "..", "src", "lua"))
DefaultKernel = os.path.expanduser("~/build/MiniDexed/sdcard/kernel8-rpi4.img")


def connect(ip, port):
	ftp = ftplib.FTP()
	ftp.connect(ip, port, timeout=15)
	ftp.login(User, Password)
	ftp.set_pasv(True)
	return ftp


def remote(path):
	return Root + "/" + path.lstrip("/")


def mkdirs(ftp, path):
	"""Makes the folders of a remote file's path"""
	parts = path.strip("/").split("/")[:-1]
	cur = ""
	for part in parts:
		cur += "/" + part
		try:
			ftp.mkd(cur)
		except (ftplib.error_perm, ftplib.error_temp):
			pass		# there already (MiniDexed's server: 450)


def put(ftp, local, rpath):
	mkdirs(ftp, rpath)
	with open(local, "rb") as f:
		ftp.storbinary("STOR " + rpath, f)
	print(f"{local} -> {rpath} ({os.path.getsize(local)} bytes)")


def close(ftp):
	"""Ends the session without BYE (which would reboot)"""
	try:
		ftp.close()
	except OSError:
		pass


def bye(ftp):
	try:
		print(ftp.sendcmd("BYE"))
	except (ftplib.Error, OSError, EOFError):
		pass
	close(ftp)


def lua_name(path):
	"""The path under SD:/lua/ for a module file"""
	full = os.path.abspath(path)
	if full.startswith(SrcLua + os.sep):
		return os.path.relpath(full, SrcLua).replace(os.sep, "/")
	return os.path.basename(path)


def console_reset():
	subprocess.run([sys.executable, os.path.join(HERE, "hwconsole.py"), "send",
			"-t", "15", "-u", "Lua main started|Safe mode", "reset"], check=False)


def main():
	p = argparse.ArgumentParser(description="MiniDexed's SD card over FTP")
	p.add_argument("--ip", default=os.environ.get("MINIDEXED_IP"))
	p.add_argument("--port", type=int, default=21)
	sub = p.add_subparsers(dest="cmd", required=True)
	s = sub.add_parser("lua")
	s.add_argument("--no-reset", action="store_true")
	s.add_argument("files", nargs="+")
	s = sub.add_parser("kernel")
	s.add_argument("file", nargs="?", default=DefaultKernel)
	s = sub.add_parser("put")
	s.add_argument("local")
	s.add_argument("remote")
	s = sub.add_parser("get")
	s.add_argument("remote")
	s.add_argument("local", nargs="?")
	s = sub.add_parser("rm")
	s.add_argument("remote")
	s = sub.add_parser("ls")
	s.add_argument("remote", nargs="?", default="")
	sub.add_parser("reboot")
	a = p.parse_args()
	if not a.ip:
		sys.exit("deploy: no address: --ip or $MINIDEXED_IP")

	ftp = connect(a.ip, a.port)
	if a.cmd == "lua":
		for f in a.files:
			put(ftp, f, remote("lua/" + lua_name(f)))
		close(ftp)
		if not a.no_reset:
			console_reset()
	elif a.cmd == "kernel":
		put(ftp, a.file, remote(os.path.basename(a.file)))
		bye(ftp)
	elif a.cmd == "put":
		put(ftp, a.local, remote(a.remote))
		close(ftp)
	elif a.cmd == "get":
		local = a.local or os.path.basename(a.remote)
		with open(local, "wb") as f:
			ftp.retrbinary("RETR " + remote(a.remote), f.write)
		print(f"{remote(a.remote)} -> {local}")
		close(ftp)
	elif a.cmd == "rm":
		ftp.delete(remote(a.remote))
		close(ftp)
	elif a.cmd == "ls":
		# MiniDexed's server lists the working folder whatever path
		# LIST is given (and NLST only its files): go there first
		ftp.cwd(remote(a.remote))
		ftp.retrlines("LIST")
		close(ftp)
	elif a.cmd == "reboot":
		bye(ftp)


if __name__ == "__main__":
	main()
